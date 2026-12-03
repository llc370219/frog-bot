package bot

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"

	"frogbot/internal/memory"
	"frogbot/internal/onefrog"
	"frogbot/internal/security"
)

const maxKnowledgeJSONBody = 2 << 20

func (b *Bot) knowledgeBrief() string {
	if b.kb == nil {
		return ""
	}
	return b.kb.BriefIndex(30, 1800)
}

func (b *Bot) broadcastKnowledgeChanged(action, id string) {
	if b.store != nil {
		b.store.Broadcast("knowledge.changed", map[string]string{
			"action": action,
			"id":     id,
		})
	}
}

func (b *Bot) enforceKnowledgeTaint(ctx context.Context, action, summary string) error {
	if b.v2 == nil || b.v2.Taint == nil || !b.v2.Taint.IsTainted() {
		return nil
	}
	hr := b.hostRuntime()
	if hr == nil || hr.SecurityGW == nil {
		return nil
	}
	dec := hr.SecurityGW.Enforce(ctx, security.ReviewInput{
		BotID:         b.ID(),
		Action:        action,
		TriggerSource: "chat:" + b.ID(),
		Summary:       summary,
		Taint:         b.v2.Taint.Snapshot(),
	})
	if dec.Verdict != security.VerdictApprove {
		return fmt.Errorf("安全审查拦截（%s）：%s", dec.By, dec.Reason)
	}
	return nil
}

// knowledgeTools exposes on-demand per-Bot knowledge base read/write tools to both the
// chat layer and background onefrog Agent. All tools are wrapped in PassSecrets so
// {{secret:NAME}} placeholders in templates stay placeholders and are never expanded.
func (b *Bot) knowledgeTools(forChat bool) []onefrog.Tool {
	mk := func(name, desc, schema string, fn func(ctx context.Context, raw json.RawMessage) (string, error)) onefrog.Tool {
		return onefrog.PassSecrets{FuncTool: onefrog.FuncTool{
			ToolName:   name,
			Desc:       desc,
			JSONSchema: schema,
			RiskFn:     safe,
			Fn: func(ctx context.Context, _ onefrog.ToolEnv, raw json.RawMessage) (string, error) {
				if ctx.Err() != nil {
					return "", ctx.Err()
				}
				if b.kb == nil {
					return "", errors.New("资料库未初始化")
				}
				return fn(ctx, raw)
			},
		}}
	}

	return []onefrog.Tool{
		mk("kb_list",
			"列出本 Bot 专属资料库的文档目录（仅 ID、分类、标题、标签、摘要与字数，不展开正文）。支持按 category 或 tag 过滤。",
			`{"type":"object","properties":{"category":{"type":"string"},"tag":{"type":"string"},"limit":{"type":"integer"}}}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, _ := readArgs[struct {
					Category string `json:"category"`
					Tag      string `json:"tag"`
					Limit    int    `json:"limit"`
				}](raw)
				res, err := b.kb.List("", v.Category, v.Tag)
				if err != nil {
					return "", err
				}
				if len(res.Items) == 0 {
					if v.Category != "" || v.Tag != "" {
						return "资料库中没有符合筛选条件的文档。", nil
					}
					return "本 Bot 的资料库目前为空。可用 kb_write 存入条例、模板、规范或参考资料。", nil
				}
				limit := v.Limit
				if limit <= 0 || limit > 100 {
					limit = 50
				}
				items := res.Items
				if len(items) > limit {
					items = items[:limit]
				}
				var sb strings.Builder
				fmt.Fprintf(&sb, "本 Bot 资料库共 %d 篇（当前匹配 %d 篇，显示 %d 篇）：\n", res.Total, len(res.Items), len(items))
				for _, m := range items {
					fmt.Fprintf(&sb, "- %s", m.ID)
					if m.Category != "" {
						fmt.Fprintf(&sb, " [%s]", m.Category)
					}
					fmt.Fprintf(&sb, " 「%s」(%d字", m.Title, m.Chars)
					if len(m.Tags) > 0 {
						fmt.Fprintf(&sb, "，标签：%s", strings.Join(m.Tags, "/"))
					}
					sb.WriteString(")")
					if sum := m.EffectiveSummary(); sum != "" {
						fmt.Fprintf(&sb, " — %s", sum)
					}
					sb.WriteByte('\n')
				}
				return sb.String(), nil
			}),

		mk("kb_search",
			"按关键词检索本 Bot 资料库（匹配标题、分类、标签、摘要与正文），返回最相关文档 ID 及命中片段，方便再按需用 kb_read 读取完整内容。",
			`{"type":"object","properties":{"query":{"type":"string"},"category":{"type":"string"},"tag":{"type":"string"},"limit":{"type":"integer"}},"required":["query"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					Query    string `json:"query"`
					Category string `json:"category"`
					Tag      string `json:"tag"`
					Limit    int    `json:"limit"`
				}](raw)
				if err != nil {
					return "", err
				}
				hits, err := b.kb.Search(v.Query, v.Category, v.Tag, v.Limit)
				if err != nil {
					return "", err
				}
				if len(hits) == 0 {
					return fmt.Sprintf("资料库中没有找到包含「%s」的文档。", v.Query), nil
				}
				var sb strings.Builder
				fmt.Fprintf(&sb, "在资料库中找到 %d 篇相关文档：\n", len(hits))
				for _, h := range hits {
					fmt.Fprintf(&sb, "- %s", h.ID)
					if h.Category != "" {
						fmt.Fprintf(&sb, " [%s]", h.Category)
					}
					fmt.Fprintf(&sb, " 「%s」(%d字)\n  片段：%s\n", h.Title, h.Chars, b.vault.Scrub(h.Snippet))
				}
				sb.WriteString("如需完整条款或模板，请调用 kb_read(id=...) 按需读取。")
				return sb.String(), nil
			}),

		mk("kb_read",
			"按需读取本 Bot 资料库中的一篇文档正文。id 可传文档 ID 或精确标题；超长文档可用 offset / limit 按字符分段读取。",
			`{"type":"object","properties":{"id":{"type":"string"},"offset":{"type":"integer"},"limit":{"type":"integer"}},"required":["id"]}`,
			func(_ context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID     string `json:"id"`
					Title  string `json:"title"`
					Offset int    `json:"offset"`
					Limit  int    `json:"limit"`
				}](raw)
				if err != nil {
					return "", err
				}
				key := strings.TrimSpace(v.ID)
				if key == "" {
					key = strings.TrimSpace(v.Title)
				}
				chunk, err := b.kb.ReadChunk(key, v.Offset, v.Limit)
				if err != nil {
					return "", err
				}
				var sb strings.Builder
				fmt.Fprintf(&sb, "# %s\n", chunk.Title)
				fmt.Fprintf(&sb, "ID: %s", chunk.ID)
				if chunk.Category != "" {
					fmt.Fprintf(&sb, " | 分类: %s", chunk.Category)
				}
				if len(chunk.Tags) > 0 {
					fmt.Fprintf(&sb, " | 标签: %s", strings.Join(chunk.Tags, ", "))
				}
				fmt.Fprintf(&sb, " | 总字数: %d | 当前片段: %d..%d\n", chunk.TotalChars, chunk.Offset, chunk.Offset+chunk.ReturnedChars)
				if chunk.Summary != "" {
					fmt.Fprintf(&sb, "摘要: %s\n", chunk.Summary)
				}
				sb.WriteString("\n")
				sb.WriteString(b.vault.Scrub(chunk.Content))
				if chunk.HasMore {
					fmt.Fprintf(&sb, "\n\n（文档较长，剩余 %d 字未显示；可继续调用 kb_read(id=%q, offset=%d) 读取后续内容）",
						chunk.TotalChars-chunk.NextOffset, chunk.ID, chunk.NextOffset)
				}
				return sb.String(), nil
			}),

		mk("kb_write",
			"在本 Bot 专属资料库中新建或更新一篇文档（适合存放条例、制度、模板、SOP、长参考资料等）。传入已有 id 则更新该篇；不传 id 时若存在唯一同名文档则更新，否则新建。mode 默认 replace（覆盖正文），也可设为 append（追加到末尾）。",
			`{"type":"object","properties":{"id":{"type":"string"},"title":{"type":"string"},"content":{"type":"string"},"category":{"type":"string"},"tags":{"type":"array","items":{"type":"string"}},"summary":{"type":"string"},"mode":{"type":"string","enum":["replace","append"]}},"required":["title","content"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[memory.KnowledgeDraft](raw)
				if err != nil {
					return "", err
				}
				if forChat {
					if err := b.enforceKnowledgeTaint(ctx, "kb_write", fmt.Sprintf("写入资料库「%s」(%s)", v.Title, v.ID)); err != nil {
						return "", err
					}
				}
				// Ensure vault secrets are never persisted verbatim into knowledge docs.
				v.Title = b.vault.Redact(v.Title)
				v.Summary = b.vault.Redact(v.Summary)
				v.Content = b.vault.Redact(v.Content)
				v.UpdatedBy = "bot"
				doc, created, err := b.kb.Upsert(v)
				if err != nil {
					return "", err
				}
				action := "updated"
				verb := "已更新"
				if created {
					action = "created"
					verb = "已存入"
				}
				b.broadcastKnowledgeChanged(action, doc.ID)
				return fmt.Sprintf("%s资料库文档 %s「%s」（共 %d 字）。用户可在资料库界面直接查看和编辑。", verb, doc.ID, doc.Title, doc.Chars), nil
			}),

		mk("kb_delete",
			"从本 Bot 专属资料库中删除一篇文档。id 可传文档 ID 或精确标题。",
			`{"type":"object","properties":{"id":{"type":"string"}},"required":["id"]}`,
			func(ctx context.Context, raw json.RawMessage) (string, error) {
				v, err := readArgs[struct {
					ID    string `json:"id"`
					Title string `json:"title"`
				}](raw)
				if err != nil {
					return "", err
				}
				key := strings.TrimSpace(v.ID)
				if key == "" {
					key = strings.TrimSpace(v.Title)
				}
				if forChat {
					if err := b.enforceKnowledgeTaint(ctx, "kb_delete", "删除资料库文档 "+key); err != nil {
						return "", err
					}
				}
				meta, err := b.kb.Delete(key)
				if err != nil {
					return "", err
				}
				b.broadcastKnowledgeChanged("deleted", meta.ID)
				return fmt.Sprintf("已从资料库删除文档 %s「%s」。", meta.ID, meta.Title), nil
			}),
	}
}

func (b *Bot) mountKnowledgeRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/knowledge", func(w http.ResponseWriter, r *http.Request) {
		if b.kb == nil {
			writeJSON(w, memory.KnowledgeListResult{Items: []memory.KnowledgeMeta{}, Categories: []string{}}, nil)
			return
		}
		q := r.URL.Query()
		res, err := b.kb.List(q.Get("q"), q.Get("category"), q.Get("tag"))
		writeJSON(w, res, err)
	})
	mux.HandleFunc("POST /api/knowledge", func(w http.ResponseWriter, r *http.Request) {
		if b.kb == nil {
			writeJSON(w, nil, errors.New("资料库未初始化"))
			return
		}
		var draft memory.KnowledgeDraft
		if !decodeJSON(w, r, &draft, maxKnowledgeJSONBody) {
			return
		}
		draft.UpdatedBy = "user"
		doc, err := b.kb.Create(draft)
		if err == nil {
			b.broadcastKnowledgeChanged("created", doc.ID)
		}
		writeJSON(w, doc, err)
	})
	mux.HandleFunc("GET /api/knowledge/{id}", func(w http.ResponseWriter, r *http.Request) {
		if b.kb == nil {
			http.NotFound(w, r)
			return
		}
		doc, err := b.kb.Get(r.PathValue("id"))
		if errors.Is(err, memory.ErrKnowledgeNotFound) {
			http.NotFound(w, r)
			return
		}
		writeJSON(w, doc, err)
	})
	updateHandler := func(w http.ResponseWriter, r *http.Request) {
		if b.kb == nil {
			http.NotFound(w, r)
			return
		}
		var draft memory.KnowledgeDraft
		if !decodeJSON(w, r, &draft, maxKnowledgeJSONBody) {
			return
		}
		draft.UpdatedBy = "user"
		doc, err := b.kb.Update(r.PathValue("id"), draft)
		if errors.Is(err, memory.ErrKnowledgeNotFound) {
			http.NotFound(w, r)
			return
		}
		if err == nil {
			b.broadcastKnowledgeChanged("updated", doc.ID)
		}
		writeJSON(w, doc, err)
	}
	mux.HandleFunc("PUT /api/knowledge/{id}", updateHandler)
	mux.HandleFunc("POST /api/knowledge/{id}", updateHandler)
	deleteHandler := func(w http.ResponseWriter, r *http.Request) {
		if b.kb == nil {
			http.NotFound(w, r)
			return
		}
		meta, err := b.kb.Delete(r.PathValue("id"))
		if errors.Is(err, memory.ErrKnowledgeNotFound) {
			http.NotFound(w, r)
			return
		}
		if err == nil {
			b.broadcastKnowledgeChanged("deleted", meta.ID)
		}
		writeJSON(w, map[string]any{"ok": err == nil, "id": meta.ID}, err)
	}
	mux.HandleFunc("DELETE /api/knowledge/{id}", deleteHandler)
	mux.HandleFunc("POST /api/knowledge/{id}/delete", deleteHandler)
}
