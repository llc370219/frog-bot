package remote

import (
	"bytes"
	"context"
	"crypto/ecdh"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"github.com/gorilla/websocket"
)

// e2eeInbound bridges BOTH:
//  1. An outbound standard WSS (443) connection to a zero-knowledge Blind Relay
//     (official relay.632219.xyz, free Cloudflare Workers Durable Object, or self-hosted VPS)
//  2. A direct authenticated E2EE WebSocket listener (e.g. :8089 for LAN or bare-IP VPS,
//     plus `/api/v2/e2ee/ws` on the main HTTP server behind Caddy/Nginx) accepting ONLY
//     X25519+PSK+AES-256-GCM encrypted envelopes.
type e2eeInbound struct {
	hostID       string
	staticPriv   *ecdh.PrivateKey
	staticPub    string
	relayURL     string
	relayToken   string
	lanListen    string
	handler      http.Handler
	internalDial func(devID string) (net.Conn, error)
	dialer       *websocket.Dialer
	replay       *e2eeReplayCache

	mu             sync.RWMutex
	peers          map[string]P2PPeerCredential // peerIDHex -> cred
	relayConnected bool
	relayErr       string
	lanPort        int
	streams        map[string]context.CancelFunc
	wsTunnels      map[string]*e2eeHostWS

	ctx    context.Context
	cancel context.CancelFunc
	lanSrv *http.Server
	wg     sync.WaitGroup
}

type e2eeHostWS struct {
	ws  *websocket.Conn
	wmu sync.Mutex
}

func (h *e2eeHostWS) writeMsg(mt int, data []byte) error {
	h.wmu.Lock()
	defer h.wmu.Unlock()
	_ = h.ws.SetWriteDeadline(time.Now().Add(15 * time.Second))
	return h.ws.WriteMessage(mt, data)
}

func (h *e2eeHostWS) close() {
	_ = h.ws.Close()
}

// e2eeReplayCache prevents a compromised relay from replaying captured E2EEEnvelope frames.
type e2eeReplayCache struct {
	mu      sync.Mutex
	seen    map[string]int64
	maxSize int
	ttlSec  int64
}

func newE2EEReplayCache() *e2eeReplayCache {
	return &e2eeReplayCache{
		seen:    make(map[string]int64, 1024),
		maxSize: 65536,
		ttlSec:  24 * 3600,
	}
}

func (c *e2eeReplayCache) checkAndMark(key string, nowSec int64) bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	if exp, exists := c.seen[key]; exists && exp > nowSec {
		return false
	}
	if len(c.seen) >= c.maxSize {
		for k, exp := range c.seen {
			if exp <= nowSec {
				delete(c.seen, k)
			}
		}
		// Still over cap: evict ~1/4 arbitrarily to bound RAM strictly.
		if len(c.seen) >= c.maxSize {
			drop := c.maxSize / 4
			for k := range c.seen {
				delete(c.seen, k)
				drop--
				if drop <= 0 {
					break
				}
			}
		}
	}
	c.seen[key] = nowSec + c.ttlSec
	return true
}

func startE2EEInbound(privB64, pubB64, relayURL, relayToken, lanListen string, handler http.Handler, internalDial func(devID string) (net.Conn, error), dialer *websocket.Dialer) (*e2eeInbound, error) {
	privRaw, err := decodeBase64Flexible(privB64)
	if err != nil || len(privRaw) != 32 {
		return nil, errors.New("无效的 E2EE 私钥")
	}
	priv, err := ecdh.X25519().NewPrivateKey(privRaw)
	if err != nil {
		return nil, err
	}
	hostID := HostIDFromP2PPubKey(pubB64)
	if hostID == "" {
		return nil, errors.New("无效的 E2EE 公钥")
	}
	if dialer == nil {
		dialer = websocket.DefaultDialer
	}
	ctx, cancel := context.WithCancel(context.Background())
	inb := &e2eeInbound{
		hostID:       hostID,
		staticPriv:   priv,
		staticPub:    pubB64,
		relayURL:     strings.TrimSpace(relayURL),
		relayToken:   strings.TrimSpace(relayToken),
		lanListen:    strings.TrimSpace(lanListen),
		handler:      handler,
		internalDial: internalDial,
		dialer:       dialer,
		replay:       newE2EEReplayCache(),
		peers:        make(map[string]P2PPeerCredential),
		streams:      make(map[string]context.CancelFunc),
		wsTunnels:    make(map[string]*e2eeHostWS),
		ctx:          ctx,
		cancel:       cancel,
	}

	// Optional dedicated direct E2EE WebSocket listener (for LAN or bare-IP public servers).
	// Accepts ONLY X25519+PSK E2EE envelopes; non-WS HTTP probes receive empty 404 (zero fingerprint).
	if inb.lanListen != "" && !strings.EqualFold(inb.lanListen, "off") {
		ln, err := net.Listen("tcp", inb.lanListen)
		if err == nil {
			if ta, ok := ln.Addr().(*net.TCPAddr); ok {
				inb.lanPort = ta.Port
			}
			mux := http.NewServeMux()
			mux.HandleFunc("/ws", inb.ServeDirectWS)
			mux.HandleFunc("/api/v2/e2ee/ws", inb.ServeDirectWS)
			mux.HandleFunc("/", func(w http.ResponseWriter, _ *http.Request) {
				w.WriteHeader(http.StatusNotFound)
			})
			inb.lanSrv = &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second}
			inb.wg.Add(1)
			go func() {
				defer inb.wg.Done()
				_ = inb.lanSrv.Serve(ln)
			}()
		}
	}

	if inb.relayURL != "" {
		inb.wg.Add(1)
		go inb.relayLoop()
	}
	return inb, nil
}

func (e *e2eeInbound) UpdatePeers(creds []P2PPeerCredential) {
	m := make(map[string]P2PPeerCredential, len(creds))
	for _, c := range creds {
		m[hex.EncodeToString(c.PeerID[:])] = c
	}
	e.mu.Lock()
	e.peers = m
	e.mu.Unlock()
}

func (e *e2eeInbound) Status() (hasRelay, relayOK bool, relayErr string, lanPort int) {
	e.mu.RLock()
	defer e.mu.RUnlock()
	return e.relayURL != "", e.relayConnected, e.relayErr, e.lanPort
}

func (e *e2eeInbound) Close() error {
	e.cancel()
	if e.lanSrv != nil {
		sctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		_ = e.lanSrv.Shutdown(sctx)
		cancel()
	}
	e.mu.Lock()
	for _, c := range e.streams {
		c()
	}
	e.streams = map[string]context.CancelFunc{}
	for _, wt := range e.wsTunnels {
		wt.close()
	}
	e.wsTunnels = map[string]*e2eeHostWS{}
	e.mu.Unlock()
	e.wg.Wait()
	return nil
}

func (e *e2eeInbound) buildRelayDialURL() (string, error) {
	raw := strings.TrimSpace(e.relayURL)
	if strings.HasPrefix(raw, "https://") {
		raw = "wss://" + strings.TrimPrefix(raw, "https://")
	} else if strings.HasPrefix(raw, "http://") {
		raw = "ws://" + strings.TrimPrefix(raw, "http://")
	} else if !strings.Contains(raw, "://") {
		raw = "wss://" + raw
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	if u.Path == "" || u.Path == "/" {
		u.Path = "/ws"
	}
	q := u.Query()
	q.Set("role", "host")
	q.Set("room", e.hostID)
	if e.relayToken != "" {
		q.Set("token", e.relayToken)
	}
	u.RawQuery = q.Encode()
	return u.String(), nil
}

func (e *e2eeInbound) relayLoop() {
	defer e.wg.Done()
	backoff := time.Second
	for e.ctx.Err() == nil {
		dialURL, err := e.buildRelayDialURL()
		if err != nil {
			e.setRelayState(false, "中继地址无效: "+err.Error())
			return
		}
		dctx, dcancel := context.WithTimeout(e.ctx, 12*time.Second)
		ws, _, err := e.dialer.DialContext(dctx, dialURL, nil)
		dcancel()
		if err != nil {
			e.setRelayState(false, err.Error())
			select {
			case <-time.After(backoff):
				if backoff < 15*time.Second {
					backoff *= 2
				}
			case <-e.ctx.Done():
				return
			}
			continue
		}

		backoff = time.Second
		e.setRelayState(true, "")
		e.serveWSLoop(ws, true)
		_ = ws.Close()
		e.setRelayState(false, "连接断开，正在重连")
	}
}

func (e *e2eeInbound) setRelayState(ok bool, errMsg string) {
	e.mu.Lock()
	e.relayConnected = ok
	e.relayErr = errMsg
	e.mu.Unlock()
}

// ServeDirectWS upgrades a direct LAN, bare-IP VPS, or Caddy/Nginx reverse-proxied
// `/api/v2/e2ee/ws` WebSocket connection. Every frame is authenticated via X25519+PSK+AES-256-GCM.
func (e *e2eeInbound) ServeDirectWS(w http.ResponseWriter, r *http.Request) {
	up := websocket.Upgrader{
		ReadBufferSize:  64 << 10,
		WriteBufferSize: 64 << 10,
		CheckOrigin:     func(*http.Request) bool { return true },
	}
	ws, err := up.Upgrade(w, r, nil)
	if err != nil {
		return
	}
	defer ws.Close()
	e.serveWSLoop(ws, false)
}

func (e *e2eeInbound) serveWSLoop(ws *websocket.Conn, sendKeepalive bool) {
	ws.SetReadLimit(16 << 20)
	var wmu sync.Mutex
	writeText := func(b []byte) error {
		wmu.Lock()
		defer wmu.Unlock()
		_ = ws.SetWriteDeadline(time.Now().Add(15 * time.Second))
		return ws.WriteMessage(websocket.TextMessage, b)
	}

	connCtx, connCancel := context.WithCancel(e.ctx)
	defer connCancel()
	go func() {
		<-connCtx.Done()
		_ = ws.Close()
	}()

	if sendKeepalive {
		go func() {
			tk := time.NewTicker(25 * time.Second)
			defer tk.Stop()
			for {
				select {
				case <-connCtx.Done():
					return
				case <-tk.C:
					// Plain "ping" matches Cloudflare DO WebSocket Auto-Response (0 hibernation wake cost!)
					if err := writeText([]byte("ping")); err != nil {
						connCancel()
						return
					}
				}
			}
		}()
	}

	// Cache derived X25519+PSK session keys per (peerID, ephPub) on this connection
	// to avoid repeating expensive scalar multiplications on every frame.
	type cachedSess struct {
		key    []byte
		peerID string
		devID  string
		psk    [32]byte
	}
	keyCache := make(map[string]cachedSess, 8)

	for connCtx.Err() == nil {
		mt, data, err := ws.ReadMessage()
		if err != nil {
			return
		}
		if mt != websocket.TextMessage {
			continue
		}
		trimmed := strings.TrimSpace(string(data))
		if trimmed == "pong" || trimmed == "ping" {
			if trimmed == "ping" {
				_ = writeText([]byte("pong"))
			}
			continue
		}
		var env E2EEEnvelope
		if json.Unmarshal(data, &env) != nil || env.Ciphertext == "" || env.Nonce == "" || env.EphPub == "" {
			continue
		}
		peerID, ok := strings.CutPrefix(env.From, "client:")
		if !ok || peerID == "" {
			continue
		}
		e.mu.RLock()
		cred, exists := e.peers[peerID]
		e.mu.RUnlock()
		if !exists {
			continue
		}

		cacheKey := peerID + "|" + env.EphPub
		cs, hit := keyCache[cacheKey]
		if !hit || cs.psk != cred.PeerPSK || cs.devID != cred.DevID {
			ephBytes, err := decodeBase64Flexible(env.EphPub)
			if err != nil || len(ephBytes) != 32 {
				continue
			}
			sessionKey, err := DeriveE2EESessionKey(e.staticPriv, ephBytes, cred.PeerPSK[:], e.hostID, peerID)
			if err != nil {
				continue
			}
			if len(keyCache) >= 64 {
				clear(keyCache)
			}
			cs = cachedSess{key: sessionKey, peerID: peerID, devID: cred.DevID, psk: cred.PeerPSK}
			keyCache[cacheKey] = cs
		}

		plain, err := OpenE2EE(cs.key, env)
		if err != nil {
			continue
		}
		// Anti-replay: reject duplicate (peerID, ephPub, nonce) frames from a compromised relay.
		nowSec := time.Now().Unix()
		if e.replay != nil && !e.replay.checkAndMark(peerID+"|"+env.EphPub+"|"+env.Nonce, nowSec) {
			continue
		}

		var inner E2EEInnerFrame
		if json.Unmarshal(plain, &inner) != nil {
			continue
		}
		// Optional freshness check: if client sends Timestamp (ts), reject frames skewed > 5 minutes.
		if inner.Timestamp > 0 {
			diff := nowSec - inner.Timestamp
			if diff < -300 || diff > 300 {
				continue
			}
		}

		sessionKey := cs.key
		ephPub := env.EphPub
		replyEncrypted := func(fr E2EEInnerFrame) error {
			raw, err := json.Marshal(fr)
			if err != nil {
				return err
			}
			outEnv, err := SealE2EE(sessionKey, "host", "client:"+peerID, ephPub, raw)
			if err != nil {
				return err
			}
			wire, err := json.Marshal(outEnv)
			if err != nil {
				return err
			}
			return writeText(wire)
		}

		switch inner.Type {
		case "ping":
			_ = replyEncrypted(E2EEInnerFrame{Type: "pong", Timestamp: time.Now().Unix()})
		case "cancel":
			e.cancelStream(peerID + ":" + inner.Stream)
		case "req":
			go e.handleHTTPRequest(connCtx, cred.DevID, peerID, inner, replyEncrypted)
		case "ws_open":
			go e.handleWSOpen(connCtx, cred.DevID, peerID, inner, replyEncrypted)
		case "ws_msg":
			e.handleWSMsg(peerID, inner)
		case "ws_close":
			e.closeWSTunnel(peerID + ":" + inner.Stream)
		}
	}
}

func (e *e2eeInbound) cancelStream(key string) {
	e.mu.Lock()
	c := e.streams[key]
	delete(e.streams, key)
	wt := e.wsTunnels[key]
	delete(e.wsTunnels, key)
	e.mu.Unlock()
	if c != nil {
		c()
	}
	if wt != nil {
		wt.close()
	}
}

func (e *e2eeInbound) closeWSTunnel(key string) {
	e.mu.Lock()
	wt := e.wsTunnels[key]
	delete(e.wsTunnels, key)
	e.mu.Unlock()
	if wt != nil {
		wt.close()
	}
}

func (e *e2eeInbound) handleWSMsg(peerID string, fr E2EEInnerFrame) {
	key := peerID + ":" + fr.Stream
	e.mu.RLock()
	wt := e.wsTunnels[key]
	e.mu.RUnlock()
	if wt == nil {
		return
	}
	var payload []byte
	if fr.BodyB64 != "" {
		b, err := base64.StdEncoding.DecodeString(fr.BodyB64)
		if err != nil {
			b, _ = decodeBase64Flexible(fr.BodyB64)
		}
		payload = b
	}
	mt := websocket.TextMessage
	if strings.EqualFold(fr.Opcode, "binary") {
		mt = websocket.BinaryMessage
	}
	if err := wt.writeMsg(mt, payload); err != nil {
		e.closeWSTunnel(key)
	}
}

// handleWSOpen upgrades a multiplexed WebSocket stream (e.g. `/api/v2/ws`) over the E2EE tunnel
// by dialing the host's in-memory HTTP server via `internalDial(devID)`.
func (e *e2eeInbound) handleWSOpen(connCtx context.Context, devID, peerID string, openFrame E2EEInnerFrame, send func(E2EEInnerFrame) error) {
	if e.internalDial == nil {
		_ = send(E2EEInnerFrame{Type: "ws_close", Stream: openFrame.Stream, Error: "WebSocket 隧道不可用"})
		return
	}
	path := openFrame.Path
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	hdr := make(http.Header, len(openFrame.Headers))
	for k, v := range openFrame.Headers {
		// Skip hop-by-hop WS handshake headers; gorilla/websocket sets them cleanly.
		lk := strings.ToLower(k)
		if lk == "upgrade" || lk == "connection" || strings.HasPrefix(lk, "sec-websocket-") {
			continue
		}
		hdr.Set(k, v)
	}
	d := &websocket.Dialer{
		NetDialContext: func(_ context.Context, _, _ string) (net.Conn, error) {
			return e.internalDial(devID)
		},
		HandshakeTimeout: 10 * time.Second,
	}
	dctx, dcancel := context.WithTimeout(connCtx, 10*time.Second)
	localWS, resp, err := d.DialContext(dctx, "ws://frog.internal"+path, hdr)
	dcancel()
	if err != nil {
		code := 502
		if resp != nil {
			code = resp.StatusCode
		}
		_ = send(E2EEInnerFrame{Type: "ws_close", Stream: openFrame.Stream, Status: code, Error: err.Error()})
		return
	}

	key := peerID + ":" + openFrame.Stream
	wt := &e2eeHostWS{ws: localWS}
	e.mu.Lock()
	if old := e.wsTunnels[key]; old != nil {
		old.close()
	}
	e.wsTunnels[key] = wt
	e.mu.Unlock()

	defer func() {
		e.closeWSTunnel(key)
		_ = send(E2EEInnerFrame{Type: "ws_close", Stream: openFrame.Stream, EOF: true})
	}()

	if err := send(E2EEInnerFrame{Type: "ws_opened", Stream: openFrame.Stream, Status: http.StatusSwitchingProtocols}); err != nil {
		return
	}

	go func() {
		<-connCtx.Done()
		wt.close()
	}()

	for {
		mt, data, err := localWS.ReadMessage()
		if err != nil {
			return
		}
		op := "text"
		if mt == websocket.BinaryMessage {
			op = "binary"
		}
		if err := send(E2EEInnerFrame{
			Type:    "ws_msg",
			Stream:  openFrame.Stream,
			Opcode:  op,
			BodyB64: base64.StdEncoding.EncodeToString(data),
		}); err != nil {
			return
		}
	}
}

func (e *e2eeInbound) handleHTTPRequest(connCtx context.Context, devID, peerID string, reqFrame E2EEInnerFrame, send func(E2EEInnerFrame) error) {
	streamKey := peerID + ":" + reqFrame.Stream
	rctx, cancel := context.WithCancel(connCtx)
	e.mu.Lock()
	e.streams[streamKey] = cancel
	e.mu.Unlock()
	defer func() {
		cancel()
		e.mu.Lock()
		delete(e.streams, streamKey)
		e.mu.Unlock()
	}()

	var bodyReader io.Reader
	if reqFrame.BodyB64 != "" {
		rawBody, err := base64.StdEncoding.DecodeString(reqFrame.BodyB64)
		if err != nil {
			rawBody, _ = decodeBase64Flexible(reqFrame.BodyB64)
		}
		bodyReader = bytes.NewReader(rawBody)
	}
	method := reqFrame.Method
	if method == "" {
		method = http.MethodGet
	}
	path := reqFrame.Path
	if !strings.HasPrefix(path, "/") {
		path = "/" + path
	}
	httpReq, err := http.NewRequestWithContext(context.WithValue(rctx, devIDCtxKey{}, devID), method, "http://frog.internal"+path, bodyReader)
	if err != nil {
		_ = send(E2EEInnerFrame{Type: "resp", Stream: reqFrame.Stream, Status: 400, Error: err.Error(), EOF: true})
		return
	}
	for k, v := range reqFrame.Headers {
		httpReq.Header.Set(k, v)
	}

	rw := &e2eeResponseWriter{
		streamID: reqFrame.Stream,
		hdr:      make(http.Header),
		send:     send,
		cancel:   cancel,
	}
	e.handler.ServeHTTP(rw, httpReq)
	rw.finish()
}

// e2eeMaxChunkBytes caps each encrypted inner frame payload so:
//  1. SSE history replays coalesce hundreds of tiny writes into a handful of 48 KiB frames
//     instead of flooding relays with thousands of 10-byte frames.
//  2. Huge responses (large Coding snapshots, file downloads) never exceed the 16 MiB WS frame limit
//     after base64 + AES-GCM + JSON envelope expansion.
const e2eeMaxChunkBytes = 48 << 10

// e2eeResponseWriter implements http.ResponseWriter + http.Flusher so both standard JSON
// responses and live SSE streams (coalesced on Flush / 48 KiB boundaries) work seamlessly.
type e2eeResponseWriter struct {
	streamID    string
	hdr         http.Header
	status      int
	wroteHeader bool
	streaming   bool
	buf         bytes.Buffer
	send        func(E2EEInnerFrame) error
	cancel      context.CancelFunc
}

func (w *e2eeResponseWriter) Header() http.Header { return w.hdr }

func (w *e2eeResponseWriter) WriteHeader(code int) {
	if w.wroteHeader {
		return
	}
	w.wroteHeader = true
	w.status = code
	ct := strings.ToLower(w.hdr.Get("Content-Type"))
	if strings.Contains(ct, "text/event-stream") {
		w.streaming = true
		if err := w.send(E2EEInnerFrame{
			Type:    "resp",
			Stream:  w.streamID,
			Status:  w.status,
			Headers: flattenHeaders(w.hdr),
			EOF:     false,
		}); err != nil {
			w.cancel()
		}
	}
}

func (w *e2eeResponseWriter) flushChunks() error {
	if w.buf.Len() == 0 {
		return nil
	}
	raw := w.buf.Bytes()
	for len(raw) > 0 {
		n := len(raw)
		if n > e2eeMaxChunkBytes {
			n = e2eeMaxChunkBytes
		}
		if err := w.send(E2EEInnerFrame{
			Type:    "chunk",
			Stream:  w.streamID,
			BodyB64: base64.StdEncoding.EncodeToString(raw[:n]),
		}); err != nil {
			w.buf.Reset()
			w.cancel()
			return err
		}
		raw = raw[n:]
	}
	w.buf.Reset()
	return nil
}

func (w *e2eeResponseWriter) Write(p []byte) (int, error) {
	if !w.wroteHeader {
		w.WriteHeader(http.StatusOK)
	}
	if len(p) == 0 {
		return 0, nil
	}
	n, err := w.buf.Write(p)
	if err != nil {
		return n, err
	}
	if w.streaming && w.buf.Len() >= e2eeMaxChunkBytes {
		if err := w.flushChunks(); err != nil {
			return 0, err
		}
	}
	return n, nil
}

func (w *e2eeResponseWriter) Flush() {
	if !w.wroteHeader {
		w.WriteHeader(http.StatusOK)
	}
	if !w.streaming {
		if w.buf.Len() == 0 {
			return
		}
		// Explicit Flush on a non-SSE streaming response -> promote to chunked streaming
		w.streaming = true
		if err := w.send(E2EEInnerFrame{
			Type:    "resp",
			Stream:  w.streamID,
			Status:  w.status,
			Headers: flattenHeaders(w.hdr),
			EOF:     false,
		}); err != nil {
			w.buf.Reset()
			w.cancel()
			return
		}
	}
	_ = w.flushChunks()
}

func (w *e2eeResponseWriter) finish() {
	if !w.wroteHeader {
		w.status = http.StatusOK
	}
	if w.streaming {
		_ = w.flushChunks()
		_ = w.send(E2EEInnerFrame{Type: "end", Stream: w.streamID, EOF: true})
		return
	}
	if w.buf.Len() <= e2eeMaxChunkBytes {
		_ = w.send(E2EEInnerFrame{
			Type:    "resp",
			Stream:  w.streamID,
			Status:  w.status,
			Headers: flattenHeaders(w.hdr),
			BodyB64: base64.StdEncoding.EncodeToString(w.buf.Bytes()),
			EOF:     true,
		})
		w.buf.Reset()
		return
	}
	// Large non-SSE response (e.g. file download / big JSON): stream in safe 48 KiB chunks.
	if err := w.send(E2EEInnerFrame{
		Type:    "resp",
		Stream:  w.streamID,
		Status:  w.status,
		Headers: flattenHeaders(w.hdr),
		EOF:     false,
	}); err != nil {
		w.buf.Reset()
		return
	}
	if err := w.flushChunks(); err != nil {
		return
	}
	_ = w.send(E2EEInnerFrame{Type: "end", Stream: w.streamID, EOF: true})
}

func flattenHeaders(h http.Header) map[string]string {
	out := make(map[string]string, len(h))
	for k, vals := range h {
		if len(vals) > 0 {
			out[k] = strings.Join(vals, ", ")
		}
	}
	return out
}

// ---------- Go Reference E2EE Client (for testing & Go CLI/desktop clients) ----------

type E2EEGoClient struct {
	opts       E2EEClientOptions
	ws         *websocket.Conn
	wmu        sync.Mutex
	ephPubB64  string
	sessionKey []byte
	viaRelay   bool

	mu      sync.Mutex
	streams map[string]chan E2EEInnerFrame
	closed  chan struct{}
}

func buildE2EERelayClientURL(opts E2EEClientOptions) (string, error) {
	raw := strings.TrimSpace(opts.RelayURL)
	if raw == "" {
		return "", errors.New("未配置中继地址")
	}
	if strings.HasPrefix(raw, "https://") {
		raw = "wss://" + strings.TrimPrefix(raw, "https://")
	} else if strings.HasPrefix(raw, "http://") {
		raw = "ws://" + strings.TrimPrefix(raw, "http://")
	} else if !strings.Contains(raw, "://") {
		raw = "wss://" + raw
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	if u.Path == "" || u.Path == "/" {
		u.Path = "/ws"
	}
	q := u.Query()
	q.Set("role", "client")
	q.Set("room", opts.HostID)
	q.Set("peer", opts.PeerIDHex)
	if opts.RelayToken != "" {
		q.Set("token", opts.RelayToken)
	}
	u.RawQuery = q.Encode()
	return u.String(), nil
}

func buildE2EEDirectClientURL(opts E2EEClientOptions) (string, error) {
	raw := strings.TrimSpace(opts.LANAddr)
	if raw == "" {
		return "", errors.New("未配置直连地址")
	}
	if strings.HasPrefix(raw, "https://") {
		raw = "wss://" + strings.TrimPrefix(raw, "https://")
	} else if strings.HasPrefix(raw, "http://") {
		raw = "ws://" + strings.TrimPrefix(raw, "http://")
	} else if !strings.Contains(raw, "://") {
		raw = "ws://" + raw + "/ws"
	}
	u, err := url.Parse(raw)
	if err != nil {
		return "", err
	}
	if u.Path == "" || u.Path == "/" {
		u.Path = "/ws"
	}
	return u.String(), nil
}

func DialE2EEClient(ctx context.Context, rawURI string, dialer *websocket.Dialer) (*E2EEGoClient, error) {
	opts, err := ParseE2EEURI(rawURI)
	if err != nil {
		return nil, err
	}
	ephPriv, err := ecdh.X25519().GenerateKey(randReader)
	if err != nil {
		return nil, err
	}
	hostPub, err := decodeBase64Flexible(opts.ServerPubB64)
	if err != nil {
		return nil, err
	}
	psk, err := hex.DecodeString(opts.PeerPSKHex)
	if err != nil {
		return nil, err
	}
	key, err := DeriveE2EESessionKey(ephPriv, hostPub, psk, opts.HostID, opts.PeerIDHex)
	if err != nil {
		return nil, err
	}
	ephPubB64 := base64.RawURLEncoding.EncodeToString(ephPriv.PublicKey().Bytes())

	if dialer == nil {
		dialer = websocket.DefaultDialer
	}

	type dialAttempt struct {
		url      string
		viaRelay bool
		timeout  time.Duration
	}
	var attempts []dialAttempt
	if opts.RoutePriority == RoutePriorityLAN {
		if u, err := buildE2EEDirectClientURL(opts); err == nil {
			attempts = append(attempts, dialAttempt{url: u, viaRelay: false, timeout: 800 * time.Millisecond})
		}
		if u, err := buildE2EERelayClientURL(opts); err == nil {
			attempts = append(attempts, dialAttempt{url: u, viaRelay: true, timeout: 10 * time.Second})
		}
	} else {
		// 默认策略：公网中继为主，局域网/直连为次选（若未配置中继则直接连直连地址）
		if u, err := buildE2EERelayClientURL(opts); err == nil {
			attempts = append(attempts, dialAttempt{url: u, viaRelay: true, timeout: 8 * time.Second})
		}
		if u, err := buildE2EEDirectClientURL(opts); err == nil {
			attempts = append(attempts, dialAttempt{url: u, viaRelay: false, timeout: 3 * time.Second})
		}
	}
	if len(attempts) == 0 {
		return nil, errors.New("E2EE 链接缺少可用的中继或直连地址")
	}

	var ws *websocket.Conn
	var viaRelay bool
	var lastErr error
	for _, a := range attempts {
		dctx, dcancel := context.WithTimeout(ctx, a.timeout)
		conn, _, derr := dialer.DialContext(dctx, a.url, nil)
		dcancel()
		if derr == nil {
			ws = conn
			viaRelay = a.viaRelay
			break
		}
		lastErr = derr
	}
	if ws == nil {
		return nil, lastErr
	}

	c := &E2EEGoClient{
		opts:       opts,
		ws:         ws,
		ephPubB64:  ephPubB64,
		sessionKey: key,
		viaRelay:   viaRelay,
		streams:    make(map[string]chan E2EEInnerFrame),
		closed:     make(chan struct{}),
	}
	go c.readLoop()
	return c, nil
}

func (c *E2EEGoClient) ViaRelay() bool { return c.viaRelay }

func (c *E2EEGoClient) Close() error {
	return c.ws.Close()
}

func (c *E2EEGoClient) readLoop() {
	defer close(c.closed)
	for {
		mt, data, err := c.ws.ReadMessage()
		if err != nil {
			return
		}
		if mt != websocket.TextMessage {
			continue
		}
		var env E2EEEnvelope
		if json.Unmarshal(data, &env) != nil || env.Ciphertext == "" {
			continue
		}
		pt, err := OpenE2EE(c.sessionKey, env)
		if err != nil {
			continue
		}
		var fr E2EEInnerFrame
		if json.Unmarshal(pt, &fr) != nil {
			continue
		}
		c.mu.Lock()
		ch := c.streams[fr.Stream]
		c.mu.Unlock()
		if ch != nil {
			select {
			case ch <- fr:
			default:
			}
		}
	}
}

func (c *E2EEGoClient) sendInner(fr E2EEInnerFrame) error {
	raw, err := json.Marshal(fr)
	if err != nil {
		return err
	}
	env, err := SealE2EE(c.sessionKey, "client:"+c.opts.PeerIDHex, "host", c.ephPubB64, raw)
	if err != nil {
		return err
	}
	wire, err := json.Marshal(env)
	if err != nil {
		return err
	}
	c.wmu.Lock()
	defer c.wmu.Unlock()
	return c.ws.WriteMessage(websocket.TextMessage, wire)
}

func (c *E2EEGoClient) DoRequest(ctx context.Context, method, path string, body []byte) (int, []byte, error) {
	status, _, out, err := c.DoRequestWithHeaders(ctx, method, path, nil, body)
	return status, out, err
}

func (c *E2EEGoClient) DoRequestWithHeaders(ctx context.Context, method, path string, headers map[string]string, body []byte) (int, map[string]string, []byte, error) {
	sid := randomHex(6)
	ch := make(chan E2EEInnerFrame, 32)
	c.mu.Lock()
	c.streams[sid] = ch
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
	}()

	fr := E2EEInnerFrame{
		Type:      "req",
		Stream:    sid,
		Method:    method,
		Path:      path,
		Headers:   headers,
		Timestamp: time.Now().Unix(),
	}
	if len(body) > 0 {
		fr.BodyB64 = base64.StdEncoding.EncodeToString(body)
	}
	if err := c.sendInner(fr); err != nil {
		return 0, nil, nil, err
	}

	var status int
	respHeaders := map[string]string{}
	var out bytes.Buffer
	for {
		select {
		case resp := <-ch:
			if resp.Error != "" {
				return resp.Status, respHeaders, nil, errors.New(resp.Error)
			}
			if resp.Status > 0 {
				status = resp.Status
			}
			for k, v := range resp.Headers {
				respHeaders[k] = v
			}
			if resp.BodyB64 != "" {
				b, _ := base64.StdEncoding.DecodeString(resp.BodyB64)
				out.Write(b)
			}
			if resp.EOF || resp.Type == "end" {
				return status, respHeaders, out.Bytes(), nil
			}
		case <-c.closed:
			return 0, nil, nil, errors.New("E2EE tunnel closed")
		case <-ctx.Done():
			_ = c.sendInner(E2EEInnerFrame{Type: "cancel", Stream: sid})
			return 0, nil, nil, ctx.Err()
		}
	}
}

// StreamHTTP streams an HTTP/SSE response directly into w without buffering the whole stream.
func (c *E2EEGoClient) StreamHTTP(ctx context.Context, w http.ResponseWriter, method, path string, headers map[string]string, body []byte) error {
	sid := randomHex(6)
	ch := make(chan E2EEInnerFrame, 64)
	c.mu.Lock()
	c.streams[sid] = ch
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
	}()

	fr := E2EEInnerFrame{
		Type:      "req",
		Stream:    sid,
		Method:    method,
		Path:      path,
		Headers:   headers,
		Timestamp: time.Now().Unix(),
	}
	if len(body) > 0 {
		fr.BodyB64 = base64.StdEncoding.EncodeToString(body)
	}
	if err := c.sendInner(fr); err != nil {
		return err
	}

	fl, _ := w.(http.Flusher)
	wroteHeader := false
	for {
		select {
		case resp := <-ch:
			if resp.Error != "" {
				return errors.New(resp.Error)
			}
			if !wroteHeader && (resp.Type == "resp" || resp.Status > 0) {
				for k, v := range resp.Headers {
					lk := strings.ToLower(k)
					if lk == "transfer-encoding" || lk == "connection" || lk == "content-length" {
						continue
					}
					w.Header().Set(k, v)
				}
				code := resp.Status
				if code <= 0 {
					code = http.StatusOK
				}
				w.WriteHeader(code)
				wroteHeader = true
			}
			if resp.BodyB64 != "" {
				b, _ := base64.StdEncoding.DecodeString(resp.BodyB64)
				if len(b) > 0 {
					if !wroteHeader {
						w.WriteHeader(http.StatusOK)
						wroteHeader = true
					}
					_, _ = w.Write(b)
					if fl != nil {
						fl.Flush()
					}
				}
			}
			if resp.EOF || resp.Type == "end" {
				if !wroteHeader {
					w.WriteHeader(http.StatusOK)
				}
				return nil
			}
		case <-c.closed:
			return errors.New("E2EE tunnel closed")
		case <-ctx.Done():
			_ = c.sendInner(E2EEInnerFrame{Type: "cancel", Stream: sid})
			return ctx.Err()
		}
	}
}

// E2EEWSConn represents a multiplexed WebSocket stream tunneled over E2EE (e.g. `/api/v2/ws`).
type E2EEWSConn struct {
	client *E2EEGoClient
	sid    string
	ch     chan E2EEInnerFrame
	closed chan struct{}
	once   sync.Once
}

func (c *E2EEGoClient) OpenWS(ctx context.Context, path string, headers map[string]string) (*E2EEWSConn, error) {
	sid := randomHex(6)
	ch := make(chan E2EEInnerFrame, 64)
	c.mu.Lock()
	c.streams[sid] = ch
	c.mu.Unlock()

	if err := c.sendInner(E2EEInnerFrame{
		Type:      "ws_open",
		Stream:    sid,
		Path:      path,
		Headers:   headers,
		Timestamp: time.Now().Unix(),
	}); err != nil {
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
		return nil, err
	}

	select {
	case resp := <-ch:
		if resp.Type == "ws_opened" {
			return &E2EEWSConn{client: c, sid: sid, ch: ch, closed: make(chan struct{})}, nil
		}
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
		if resp.Error != "" {
			return nil, errors.New(resp.Error)
		}
		return nil, errors.New("WebSocket 隧道握手失败")
	case <-c.closed:
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
		return nil, errors.New("E2EE tunnel closed")
	case <-ctx.Done():
		c.mu.Lock()
		delete(c.streams, sid)
		c.mu.Unlock()
		_ = c.sendInner(E2EEInnerFrame{Type: "ws_close", Stream: sid})
		return nil, ctx.Err()
	}
}

func (w *E2EEWSConn) WriteText(msg []byte) error {
	return w.client.sendInner(E2EEInnerFrame{
		Type:    "ws_msg",
		Stream:  w.sid,
		Opcode:  "text",
		BodyB64: base64.StdEncoding.EncodeToString(msg),
	})
}

func (w *E2EEWSConn) ReadMessage(ctx context.Context) ([]byte, error) {
	select {
	case fr := <-w.ch:
		if fr.Type == "ws_close" || fr.EOF {
			w.Close()
			if fr.Error != "" {
				return nil, errors.New(fr.Error)
			}
			return nil, io.EOF
		}
		if fr.BodyB64 == "" {
			return nil, nil
		}
		return base64.StdEncoding.DecodeString(fr.BodyB64)
	case <-w.closed:
		return nil, io.EOF
	case <-w.client.closed:
		return nil, io.EOF
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (w *E2EEWSConn) Close() error {
	w.once.Do(func() {
		close(w.closed)
		w.client.mu.Lock()
		delete(w.client.streams, w.sid)
		w.client.mu.Unlock()
		_ = w.client.sendInner(E2EEInnerFrame{Type: "ws_close", Stream: w.sid})
	})
	return nil
}

var randReader = newCryptoRandReader()

type cryptoRandReader struct{}

func newCryptoRandReader() io.Reader { return cryptoRandReader{} }
func (cryptoRandReader) Read(p []byte) (int, error) {
	hexStr := randomHex(len(p))
	b, _ := hex.DecodeString(hexStr)
	copy(p, b)
	return len(p), nil
}
