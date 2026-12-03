package memory

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestKnowledgeStoreCRUDAndSearch(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "knowledge")
	st := NewKnowledgeStore(dir)

	// Empty list
	empty, err := st.List("", "", "")
	if err != nil {
		t.Fatalf("empty list: %v", err)
	}
	if empty.Total != 0 || len(empty.Items) != 0 {
		t.Fatalf("expected empty list, got %+v", empty)
	}

	// Create regulation doc with markdown horizontal rules (ensure --- in body doesn't break frontmatter)
	doc1, err := st.Create(KnowledgeDraft{
		Title:     "出差与报销条例",
		Category:  "条例",
		Tags:      []string{"报销", "差旅", "报销"},
		Summary:   "差旅住宿与机票审批标准",
		Content:   "# 报销规定\n\n一线城市住宿上限 600 元/晚。\n\n---\n\n需在归来后 7 日内提交发票。",
		UpdatedBy: "user",
	})
	if err != nil {
		t.Fatalf("create doc1: %v", err)
	}
	if !strings.HasPrefix(doc1.ID, "kb_") {
		t.Fatalf("unexpected id: %s", doc1.ID)
	}
	if len(doc1.Tags) != 2 {
		t.Fatalf("expected deduplicated tags, got %v", doc1.Tags)
	}

	// Reload and verify body survived --- horizontal rule intact
	got, err := st.Get(doc1.ID)
	if err != nil {
		t.Fatalf("get doc1: %v", err)
	}
	if got.Content != doc1.Content {
		t.Fatalf("content mismatch:\ngot:  %q\nwant: %q", got.Content, doc1.Content)
	}

	// Create template via Upsert (bot)
	doc2, created, err := st.Upsert(KnowledgeDraft{
		Title:     "周报模板",
		Category:  "模板",
		Tags:      []string{"周报"},
		Content:   "## 本周完成\n- \n\n## 下周计划\n- ",
		UpdatedBy: "bot",
	})
	if err != nil || !created {
		t.Fatalf("upsert create doc2: created=%v err=%v", created, err)
	}

	// Upsert append by title match
	doc2Updated, created, err := st.Upsert(KnowledgeDraft{
		Title:     "周报模板",
		Content:   "## 风险与阻塞\n- ",
		Mode:      "append",
		UpdatedBy: "bot",
	})
	if err != nil || created {
		t.Fatalf("upsert append doc2: created=%v err=%v", created, err)
	}
	if doc2Updated.ID != doc2.ID {
		t.Fatalf("expected same id %s, got %s", doc2.ID, doc2Updated.ID)
	}
	if !strings.Contains(doc2Updated.Content, "## 本周完成") || !strings.Contains(doc2Updated.Content, "## 风险与阻塞") {
		t.Fatalf("append did not preserve old + new content: %q", doc2Updated.Content)
	}
	if doc2Updated.Category != "模板" {
		t.Fatalf("expected existing category preserved, got %q", doc2Updated.Category)
	}

	// Search Chinese text
	hits, err := st.Search("一线城市 住宿", "", "", 5)
	if err != nil {
		t.Fatalf("search: %v", err)
	}
	if len(hits) != 1 || hits[0].ID != doc1.ID {
		t.Fatalf("expected hit for doc1, got %+v", hits)
	}
	if !strings.Contains(hits[0].Snippet, "600") {
		t.Fatalf("expected snippet to contain context, got %q", hits[0].Snippet)
	}

	// List with category filter
	filtered, err := st.List("", "模板", "")
	if err != nil {
		t.Fatalf("list filtered: %v", err)
	}
	if len(filtered.Items) != 1 || filtered.Items[0].ID != doc2.ID {
		t.Fatalf("expected 1 filtered item, got %+v", filtered.Items)
	}
	if filtered.Total != 2 || len(filtered.Categories) != 2 {
		t.Fatalf("expected total=2 & 2 categories, got total=%d cats=%v", filtered.Total, filtered.Categories)
	}

	// Paginated ReadChunk on Chinese text
	longBody := strings.Repeat("条例条款测试内容。", 200) // 1800 runes
	doc3, err := st.Create(KnowledgeDraft{Title: "超长规范", Content: longBody})
	if err != nil {
		t.Fatalf("create doc3: %v", err)
	}
	chunk1, err := st.ReadChunk("超长规范", 0, 500)
	if err != nil {
		t.Fatalf("read chunk1: %v", err)
	}
	if chunk1.ReturnedChars != 500 || !chunk1.HasMore || chunk1.NextOffset != 500 || chunk1.TotalChars != 1800 {
		t.Fatalf("unexpected chunk1: %+v", chunk1)
	}
	chunk2, err := st.ReadChunk(doc3.ID, chunk1.NextOffset, 2000)
	if err != nil {
		t.Fatalf("read chunk2: %v", err)
	}
	if chunk2.ReturnedChars != 1300 || chunk2.HasMore || chunk1.Content+chunk2.Content != longBody {
		t.Fatalf("chunks did not reassemble cleanly")
	}

	// BriefIndex should list titles/summaries without full body
	brief := st.BriefIndex(10, 1500)
	if !strings.Contains(brief, "出差与报销条例") || !strings.Contains(brief, "周报模板") {
		t.Fatalf("brief missing titles: %s", brief)
	}
	if strings.Contains(brief, "600 元/晚") {
		t.Fatalf("brief should not dump full body: %s", brief)
	}

	// Update + Delete
	updated, err := st.Update(doc1.ID, KnowledgeDraft{
		Title:    "新出差报销条例",
		Category: "条例",
		Content:  "更新后正文",
	})
	if err != nil || updated.Title != "新出差报销条例" || updated.Content != "更新后正文" {
		t.Fatalf("update failed: %+v err=%v", updated, err)
	}
	if _, err := st.Delete(doc1.ID); err != nil {
		t.Fatalf("delete: %v", err)
	}
	if _, err := st.Get(doc1.ID); err == nil {
		t.Fatalf("expected error after delete")
	}
}

func TestKnowledgeStorePlainMarkdownFallback(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "knowledge")
	if err := os.MkdirAll(dir, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "manual_note.md"), []byte("# 手动放入\n\n直接放进目录的文档也能读。"), 0o600); err != nil {
		t.Fatal(err)
	}
	st := NewKnowledgeStore(dir)
	doc, err := st.Get("manual_note")
	if err != nil {
		t.Fatalf("get plain md: %v", err)
	}
	if !strings.Contains(doc.Content, "直接放进目录") {
		t.Fatalf("unexpected content: %q", doc.Content)
	}
}
