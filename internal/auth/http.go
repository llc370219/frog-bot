package auth

import (
	"encoding/json"
	"fmt"
	"mime"
	"net/http"
	"time"
)

// 不需要登录就能访问的公开 API 路径。
func public(path string) bool {
	switch path {
	case "/api/auth/login", "/api/auth/me", "/api/health",
		"/api/v2/e2ee/ws", "/api/v2/relay/ws", "/api/v2/mesh/tunnel", "/api/v2/mesh/deliver", "/api/v2/mesh/pair-accept":
		return true
	}
	return false
}

// Middleware 要求登录：未登录时统一返回 401 JSON；写请求还要通过同源检查。
func (a *Auth) Middleware(next http.Handler) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/auth/login", a.login)
	mux.HandleFunc("POST /api/auth/logout", a.logout)
	mux.HandleFunc("GET /api/auth/me", func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		ok := a.Authenticated(r)
		user := ""
		if ok {
			user = a.Username()
		}
		writeJSON(w, http.StatusOK, map[string]any{"enabled": true, "authenticated": ok, "username": user})
	})
	mux.HandleFunc("POST /api/auth/password", a.changePassword)
	mux.Handle("/", next)
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "same-origin")
		if !SameOrigin(r) {
			writeJSON(w, http.StatusForbidden, map[string]string{"error": "拒绝跨站请求"})
			return
		}
		if !public(r.URL.Path) {
			ctx, cancel, ok := a.sessionContext(r)
			if ok {
				defer cancel()
				mux.ServeHTTP(w, r.WithContext(ctx))
				return
			}
			writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "请先登录"})
			return
		}
		mux.ServeHTTP(w, r)
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (a *Auth) login(w http.ResponseWriter, r *http.Request) {
	var in struct{ Username, Password string }
	media, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if media != "application/json" {
		writeJSON(w, http.StatusUnsupportedMediaType, map[string]string{"error": "请求必须使用 JSON"})
		return
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "请求格式不对"})
		return
	}
	ip, now := clientIP(r), a.now()
	if d := a.lim.blocked(ip, now); d > 0 {
		w.Header().Set("Retry-After", fmt.Sprint(int(d.Seconds())+1))
		writeJSON(w, http.StatusTooManyRequests, map[string]string{"error": fmt.Sprintf("密码错误次数太多，请 %s后再试", roundUp(d))})
		return
	}
	if !a.check(in.Username, in.Password) {
		a.lim.fail(ip, now)
		time.Sleep(300 * time.Millisecond)
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "用户名或密码不对"})
		return
	}
	a.lim.ok(ip)
	a.setCookie(w, r, a.issue(), int(sessionTTL.Seconds()))
	writeJSON(w, http.StatusOK, map[string]any{"ok": true, "username": a.Username()})
}

func roundUp(d time.Duration) string {
	if d >= time.Minute {
		return fmt.Sprintf("%d 分钟", int((d+time.Minute-1)/time.Minute))
	}
	return fmt.Sprintf("%d 秒", int((d+time.Second-1)/time.Second))
}

func (a *Auth) logout(w http.ResponseWriter, r *http.Request) {
	a.setCookie(w, r, "", -1)
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}

func (a *Auth) changePassword(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Old string `json:"old_password"`
		New string `json:"new_password"`
	}
	media, _, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if media != "application/json" || json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<10)).Decode(&in) != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "请求格式不对"})
		return
	}
	ip, now := clientIP(r), a.now()
	if d := a.lim.blocked(ip, now); d > 0 {
		writeJSON(w, http.StatusTooManyRequests, map[string]string{"error": fmt.Sprintf("密码错误次数太多，请 %s后再试", roundUp(d))})
		return
	}
	token, err := a.ChangePassword(in.Old, in.New)
	if err != nil {
		if err.Error() == "当前密码不对" {
			a.lim.fail(ip, now)
		}
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	a.setCookie(w, r, token, int(sessionTTL.Seconds()))
	writeJSON(w, http.StatusOK, map[string]bool{"ok": true})
}
