// Package mcpbridge implements a lightweight, dependency-free stdio-to-HTTP
// JSON-RPC 2.0 MCP bridge used by CLI Brain sessions (agy acp, claude --mcp-config, etc.)
// to invoke Frog Bot's in-process chat & orchestration tools over loopback HTTP.
package mcpbridge

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"strings"
	"time"
)

// RunStdioBridge reads newline-delimited JSON-RPC 2.0 messages from in,
// forwards each message to endpointURL with Bearer auth, and writes responses to out.
func RunStdioBridge(ctx context.Context, endpointURL, token string, in io.Reader, out io.Writer) error {
	endpointURL = strings.TrimSpace(endpointURL)
	if endpointURL == "" {
		return errors.New("mcp-bridge: --url 不能为空")
	}
	client := &http.Client{Timeout: 90 * time.Second}
	br := bufio.NewReaderSize(in, 64*1024)
	bw := bufio.NewWriterSize(out, 64*1024)

	for {
		line, err := readLine(br)
		if len(line) > 0 {
			trimmed := bytes.TrimSpace(line)
			if len(trimmed) > 0 && trimmed[0] == '{' {
				respBody, status, reqErr := forwardOnce(ctx, client, endpointURL, token, trimmed)
				if reqErr != nil {
					return reqErr
				}
				if status != http.StatusNoContent && len(bytes.TrimSpace(respBody)) > 0 {
					clean := bytes.ReplaceAll(bytes.TrimSpace(respBody), []byte("\n"), []byte(" "))
					if _, werr := bw.Write(clean); werr != nil {
						return werr
					}
					if werr := bw.WriteByte('\n'); werr != nil {
						return werr
					}
					if ferr := bw.Flush(); ferr != nil {
						return ferr
					}
				}
			}
		}
		if err != nil {
			if errors.Is(err, io.EOF) {
				return nil
			}
			return err
		}
	}
}

func readLine(br *bufio.Reader) ([]byte, error) {
	var buf []byte
	for {
		frag, isPrefix, err := br.ReadLine()
		buf = append(buf, frag...)
		if len(buf) > 16<<20 {
			return nil, errors.New("mcp-bridge: single JSON-RPC line exceeded 16 MiB")
		}
		if !isPrefix || err != nil {
			return buf, err
		}
	}
}

func forwardOnce(ctx context.Context, client *http.Client, endpointURL, token string, payload []byte) ([]byte, int, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpointURL, bytes.NewReader(payload))
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	resp, err := client.Do(req)
	if err != nil {
		return nil, 0, fmt.Errorf("mcp-bridge request failed: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 16<<20))
	if err != nil {
		return nil, resp.StatusCode, err
	}
	if resp.StatusCode >= 400 {
		return nil, resp.StatusCode, fmt.Errorf("mcp-bridge HTTP %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return body, resp.StatusCode, nil
}
