package bot

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"frogbot/internal/memory"
	"frogbot/internal/onefrog"
)

func TestPerBotKnowledgeIsolationAndHTTP(t *testing.T) {
	dir := t.TempDir()
	bs, err := OpenBots(Config{
		Name:      "主助理",
		DataDir:   filepath.Join(dir, "data"),
		Workspace: filepath.Join(dir, "ws"),
		Demo:      true,
	})
	if err != nil {
		t.Fatalf("OpenBots: %v", err)
	}
	defer bs.Close()

	h := bs.Handler()

	// Create second bot
	createBotReq := httptest.NewRequest(http.MethodPost, "/api/bots", strings.NewReader(`{"name":"法务助理","instructions":"审查合同"}`))
	createBotReq.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, createBotReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("create bot status=%d body=%s", rec.Code, rec.Body.String())
	}
	var legalBot BotProfile
	if err := json.Unmarshal(rec.Body.Bytes(), &legalBot); err != nil {
		t.Fatalf("decode bot: %v", err)
	}

	// User creates a document in main bot's knowledge base
	postMain := httptest.NewRequest(http.MethodPost, "/api/bots/main/knowledge", strings.NewReader(`{
		"title": "周报模板",
		"category": "模板",
		"tags": ["周报", "汇报"],
		"summary": "每周五提交的固定格式",
		"content": "## 本周完成\n- 项目A\n\n## 下周计划\n- 项目B"
	}`))
	postMain.Header.Set("Content-Type", "application/json")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, postMain)
	if rec.Code != http.StatusOK {
		t.Fatalf("create main doc status=%d body=%s", rec.Code, rec.Body.String())
	}
	var mainDoc memory.KnowledgeDoc
	if err := json.Unmarshal(rec.Body.Bytes(), &mainDoc); err != nil {
		t.Fatalf("decode main doc: %v", err)
	}
	if mainDoc.ID == "" || mainDoc.UpdatedBy != "user" {
		t.Fatalf("unexpected main doc: %+v", mainDoc)
	}

	// User creates a separate document in legalBot's knowledge base
	postLegal := httptest.NewRequest(http.MethodPost, "/api/bots/"+legalBot.ID+"/knowledge", strings.NewReader(`{
		"title": "合同审查条例",
		"category": "条例",
		"content": "第一条：所有对外合同必须明确违约责任上限。"
	}`))
	postLegal.Header.Set("Content-Type", "application/json")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, postLegal)
	if rec.Code != http.StatusOK {
		t.Fatalf("create legal doc status=%d body=%s", rec.Code, rec.Body.String())
	}
	var legalDoc memory.KnowledgeDoc
	_ = json.Unmarshal(rec.Body.Bytes(), &legalDoc)

	// Verify strict per-bot isolation: main only sees mainDoc, legalBot only sees legalDoc
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/bots/main/knowledge", nil))
	var mainList memory.KnowledgeListResult
	_ = json.Unmarshal(rec.Body.Bytes(), &mainList)
	if mainList.Total != 1 || len(mainList.Items) != 1 || mainList.Items[0].ID != mainDoc.ID {
		t.Fatalf("main isolation failed: %+v", mainList)
	}

	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/bots/"+legalBot.ID+"/knowledge", nil))
	var legalList memory.KnowledgeListResult
	_ = json.Unmarshal(rec.Body.Bytes(), &legalList)
	if legalList.Total != 1 || len(legalList.Items) != 1 || legalList.Items[0].ID != legalDoc.ID {
		t.Fatalf("legal isolation failed: %+v", legalList)
	}

	// Cross-bot GET must 404
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/bots/main/knowledge/"+legalDoc.ID, nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 cross-bot get, got %d", rec.Code)
	}

	// PUT update mainDoc
	updateBody := bytes.NewBufferString(`{"title":"新版周报模板","category":"模板","tags":["周报"],"summary":"更新版","content":"## 新模板内容"}`)
	putReq := httptest.NewRequest(http.MethodPut, "/api/bots/main/knowledge/"+mainDoc.ID, updateBody)
	putReq.Header.Set("Content-Type", "application/json")
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, putReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("put update status=%d body=%s", rec.Code, rec.Body.String())
	}
	var updated memory.KnowledgeDoc
	_ = json.Unmarshal(rec.Body.Bytes(), &updated)
	if updated.Title != "新版周报模板" || updated.Content != "## 新模板内容" {
		t.Fatalf("unexpected updated doc: %+v", updated)
	}

	// DELETE mainDoc
	delReq := httptest.NewRequest(http.MethodDelete, "/api/bots/main/knowledge/"+mainDoc.ID, nil)
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, delReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("delete status=%d body=%s", rec.Code, rec.Body.String())
	}
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/api/bots/main/knowledge/"+mainDoc.ID, nil))
	if rec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 after delete, got %d", rec.Code)
	}
}

func TestKnowledgeAIToolsBriefAndSecrets(t *testing.T) {
	dir := t.TempDir()
	b, err := New(Config{
		Name:      "知识助理",
		DataDir:   filepath.Join(dir, "data"),
		Workspace: filepath.Join(dir, "ws"),
		Demo:      true,
	})
	if err != nil {
		t.Fatalf("New bot: %v", err)
	}
	defer b.Close()

	// Save a secret to ensure kb_write preserves placeholders and redacts raw secret values
	if _, err := b.SaveSecret("", "CORP_API_KEY", "sk-super-secret-value-999999", "公司密钥"); err != nil {
		t.Fatalf("SaveSecret: %v", err)
	}

	ctx := context.Background()
	env := onefrog.ToolEnv{Workspace: b.cfg.Workspace, TaskID: "test"}

	// AI writes a template using kb_write (via chatG so secret pass-through & scrubbing are exercised)
	writeTool := b.chatTool.Get("kb_write")
	if writeTool == nil {
		t.Fatal("kb_write not registered in chatTool")
	}
	writeArgs := json.RawMessage(`{
		"title": "部署操作SOP",
		"category": "规范",
		"tags": ["运维", "部署"],
		"summary": "生产环境发布标准步骤",
		"content": "使用密钥占位符 {{secret:CORP_API_KEY}}，不要写明文 sk-super-secret-value-999999。"
	}`)
	out, err := b.chatG.Execute(ctx, writeTool, env, writeArgs)
	if err != nil {
		t.Fatalf("kb_write failed: %v", err)
	}
	if !strings.Contains(out, "部署操作SOP") {
		t.Fatalf("unexpected kb_write output: %s", out)
	}

	// Brief includes title & summary, NOT full content
	brief := b.brief()
	if !strings.Contains(brief, "部署操作SOP") || !strings.Contains(brief, "生产环境发布标准步骤") {
		t.Fatalf("brief missing doc index: %s", brief)
	}
	if strings.Contains(brief, "使用密钥占位符") {
		t.Fatalf("brief must not dump full body: %s", brief)
	}

	// Read via background agent tool too!
	bgRead := b.mgr.Agent.Tools.Get("kb_read")
	if bgRead == nil {
		t.Fatal("kb_read not registered in background agent tools")
	}
	readOut, err := bgRead.Execute(ctx, env, json.RawMessage(`{"id":"部署操作SOP"}`))
	if err != nil {
		t.Fatalf("kb_read failed: %v", err)
	}
	if !strings.Contains(readOut, "{{secret:CORP_API_KEY}}") {
		t.Fatalf("placeholder should be preserved verbatim, got: %s", readOut)
	}
	if strings.Contains(readOut, "sk-super-secret-value-999999") {
		t.Fatalf("raw secret value must be redacted, got: %s", readOut)
	}

	// Search via kb_search
	searchOut, err := b.chatTool.Get("kb_search").Execute(ctx, env, json.RawMessage(`{"query":"占位符"}`))
	if err != nil {
		t.Fatalf("kb_search failed: %v", err)
	}
	if !strings.Contains(searchOut, "部署操作SOP") {
		t.Fatalf("kb_search missed doc: %s", searchOut)
	}

	// List via kb_list
	listOut, err := b.chatTool.Get("kb_list").Execute(ctx, env, json.RawMessage(`{"category":"规范"}`))
	if err != nil {
		t.Fatalf("kb_list failed: %v", err)
	}
	if !strings.Contains(listOut, "部署操作SOP") {
		t.Fatalf("kb_list missed doc: %s", listOut)
	}

	// Delete via kb_delete
	delOut, err := b.chatTool.Get("kb_delete").Execute(ctx, env, json.RawMessage(`{"id":"部署操作SOP"}`))
	if err != nil {
		t.Fatalf("kb_delete failed: %v", err)
	}
	if !strings.Contains(delOut, "已从资料库删除") {
		t.Fatalf("unexpected kb_delete output: %s", delOut)
	}
}

func TestKnowledgePeerRoutesAndToolLabels(t *testing.T) {
	allowed := [][2]string{
		{http.MethodGet, "knowledge"},
		{http.MethodGet, "knowledge/kb_1234abcd"},
		{http.MethodPost, "knowledge"},
		{http.MethodPut, "knowledge/kb_1234abcd"},
		{http.MethodPost, "knowledge/kb_1234abcd"},
		{http.MethodDelete, "knowledge/kb_1234abcd"},
		{http.MethodPost, "knowledge/kb_1234abcd/delete"},
	}
	for _, tc := range allowed {
		if !peerBotRoute(tc[0], tc[1]) {
			t.Errorf("expected peerBotRoute(%s, %s) = true", tc[0], tc[1])
		}
	}
	blocked := [][2]string{
		{http.MethodGet, "knowledge/../secrets"},
		{http.MethodDelete, "schedules/sch_1"},
		{http.MethodPost, "knowledge/kb_1234/unknown"},
	}
	for _, tc := range blocked {
		if peerBotRoute(tc[0], tc[1]) {
			t.Errorf("expected peerBotRoute(%s, %s) = false", tc[0], tc[1])
		}
	}

	dir := t.TempDir()
	b, err := New(Config{
		Name:      "标签测试",
		DataDir:   filepath.Join(dir, "data"),
		Workspace: filepath.Join(dir, "ws"),
		Demo:      true,
	})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	defer b.Close()
	doc, err := b.kb.Create(memory.KnowledgeDraft{Title: "请假条例", Content: "年假 10 天"})
	if err != nil {
		t.Fatalf("Create: %v", err)
	}
	lbl := b.toolLabel("kb_read", json.RawMessage(`{"id":"`+doc.ID+`"}`))
	if lbl != "查阅了资料「请假条例」" {
		t.Fatalf("expected title-resolved label, got %q", lbl)
	}
}

func TestKnowledgeExposedToCLIBrainMCP(t *testing.T) {
	dir := t.TempDir()
	b, err := New(Config{
		Name:      "MCP资料库",
		DataDir:   filepath.Join(dir, "data"),
		Workspace: filepath.Join(dir, "ws"),
		Demo:      true,
	})
	if err != nil {
		t.Fatalf("New: %v", err)
	}
	defer b.Close()

	ms := &botMCPServer{bot: b}
	tools := ms.pureBrainTools()
	got := map[string]bool{}
	for _, tl := range tools {
		got[tl.Name()] = true
	}
	for _, want := range []string{"kb_list", "kb_search", "kb_read", "kb_write", "kb_delete"} {
		if !got[want] {
			t.Fatalf("expected %s to be exposed to CLI Brain MCP pureBrainTools", want)
		}
	}
}


