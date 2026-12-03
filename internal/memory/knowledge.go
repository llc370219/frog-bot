package memory

import (
	"crypto/rand"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"slices"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"frogbot/internal/atomicfile"
	"gopkg.in/yaml.v3"
)

const (
	KnowledgeMaxDocs          = 500
	KnowledgeMaxTitleRunes    = 120
	KnowledgeMaxCategoryRunes = 40
	KnowledgeMaxSummaryRunes  = 240
	KnowledgeMaxContentRunes  = 200_000
	KnowledgeMaxTags          = 12
	KnowledgeMaxTagRunes      = 32
	KnowledgeDefaultReadLimit = 6000
	KnowledgeMaxReadLimit     = 16000
)

var (
	ErrKnowledgeNotFound = errors.New("资料库中没有找到这篇文档")
	knowledgeIDRe        = regexp.MustCompile(`^[a-zA-Z0-9][a-zA-Z0-9_-]{2,63}$`)
)

// KnowledgeMeta holds lightweight index metadata for a knowledge base document (without full body).
type KnowledgeMeta struct {
	ID        string    `yaml:"id" json:"id"`
	Title     string    `yaml:"title" json:"title"`
	Category  string    `yaml:"category,omitempty" json:"category"`
	Tags      []string  `yaml:"tags,omitempty" json:"tags"`
	Summary   string    `yaml:"summary,omitempty" json:"summary"`
	Excerpt   string    `yaml:"-" json:"excerpt"`
	UpdatedBy string    `yaml:"updated_by,omitempty" json:"updated_by"` // "user" | "bot"
	CreatedAt time.Time `yaml:"created_at" json:"created_at"`
	UpdatedAt time.Time `yaml:"updated_at" json:"updated_at"`
	Chars     int       `yaml:"-" json:"chars"`
}

// EffectiveSummary returns Summary if set, otherwise falls back to Excerpt.
func (m KnowledgeMeta) EffectiveSummary() string {
	if s := strings.TrimSpace(m.Summary); s != "" {
		return s
	}
	return strings.TrimSpace(m.Excerpt)
}

// KnowledgeDoc is a full per-Bot knowledge base document persisted at <botDir>/knowledge/<id>.md.
type KnowledgeDoc struct {
	KnowledgeMeta
	Content string `json:"content"`
}

// KnowledgeDraft is the input payload for creating or updating a knowledge document.
type KnowledgeDraft struct {
	ID        string   `json:"id,omitempty"`
	Title     string   `json:"title"`
	Category  string   `json:"category,omitempty"`
	Tags      []string `json:"tags,omitempty"`
	Summary   string   `json:"summary,omitempty"`
	Content   string   `json:"content"`
	UpdatedBy string   `json:"updated_by,omitempty"`
	Mode      string   `json:"mode,omitempty"` // "replace" (default) | "append"
}

// KnowledgeListResult is returned by List for UI & API consumption.
type KnowledgeListResult struct {
	Items      []KnowledgeMeta `json:"items"`
	Categories []string        `json:"categories"`
	Total      int             `json:"total"`
	TotalChars int             `json:"total_chars"`
}

// KnowledgeSearchHit represents a ranked search match inside the Bot's knowledge base.
type KnowledgeSearchHit struct {
	KnowledgeMeta
	Snippet string `json:"snippet"`
	Score   int    `json:"score"`
}

// KnowledgeChunk represents an on-demand paginated read slice of a document.
type KnowledgeChunk struct {
	KnowledgeMeta
	Content       string `json:"content"`
	Offset        int    `json:"offset"`
	ReturnedChars int    `json:"returned_chars"`
	TotalChars    int    `json:"total_chars"`
	HasMore       bool   `json:"has_more"`
	NextOffset    int    `json:"next_offset,omitempty"`
}

// KnowledgeStore manages an isolated, per-Bot Markdown knowledge base directory.
type KnowledgeStore struct {
	Dir string
	mu  sync.RWMutex
}

func NewKnowledgeStore(dir string) *KnowledgeStore {
	return &KnowledgeStore{Dir: dir}
}

func newKnowledgeID() string {
	var b [6]byte
	_, _ = rand.Read(b[:])
	return "kb_" + hex.EncodeToString(b[:])
}

func validKnowledgeID(id string) bool {
	return knowledgeIDRe.MatchString(id)
}

func (s *KnowledgeStore) docPath(id string) string {
	return filepath.Join(s.Dir, id+".md")
}

func cleanSingleLine(v string) string {
	return strings.Join(strings.Fields(strings.TrimSpace(v)), " ")
}

func normalizeTags(tags []string) []string {
	out := make([]string, 0, len(tags))
	seen := make(map[string]bool, len(tags))
	for _, raw := range tags {
		for _, part := range strings.Split(raw, ",") {
			t := cleanSingleLine(part)
			if t == "" {
				continue
			}
			t = truncateRunes(t, KnowledgeMaxTagRunes)
			lk := strings.ToLower(t)
			if seen[lk] {
				continue
			}
			seen[lk] = true
			out = append(out, t)
			if len(out) >= KnowledgeMaxTags {
				return out
			}
		}
	}
	return out
}

func computeExcerpt(content string, maxRunes int) string {
	repl := strings.NewReplacer("#", " ", "`", "", "**", "", "__", "", ">", " ")
	var parts []string
	total := 0
	for _, line := range strings.Split(content, "\n") {
		l := cleanSingleLine(repl.Replace(line))
		if l == "" || l == "---" || l == "***" {
			continue
		}
		parts = append(parts, l)
		total += utf8.RuneCountInString(l) + 1
		if total >= maxRunes+20 {
			break
		}
	}
	return truncateRunes(strings.Join(parts, " "), maxRunes)
}

func parseKnowledgeDoc(fallbackID string, raw string, modTime time.Time) KnowledgeDoc {
	doc := KnowledgeDoc{
		KnowledgeMeta: KnowledgeMeta{
			ID:        fallbackID,
			Title:     fallbackID,
			Tags:      []string{},
			UpdatedBy: "user",
			CreatedAt: modTime.UTC(),
			UpdatedAt: modTime.UTC(),
		},
	}
	norm := strings.ReplaceAll(raw, "\r\n", "\n")
	if strings.HasPrefix(norm, "---\n") {
		rest := norm[4:]
		if idx := findFrontmatterEnd(rest); idx >= 0 {
			fm := rest[:idx]
			body := rest[idx+4:]
			body = strings.TrimPrefix(body, "\n")
			body = strings.TrimPrefix(body, "\n")
			body = strings.TrimRight(body, "\n")
			_ = yaml.Unmarshal([]byte(fm), &doc.KnowledgeMeta)
			doc.Content = body
		} else {
			doc.Content = strings.TrimRight(norm, "\n")
		}
	} else {
		doc.Content = strings.TrimRight(norm, "\n")
	}
	if !validKnowledgeID(doc.ID) {
		doc.ID = fallbackID
	}
	doc.Title = cleanSingleLine(doc.Title)
	if doc.Title == "" {
		doc.Title = fallbackID
	}
	doc.Category = cleanSingleLine(doc.Category)
	doc.Summary = cleanSingleLine(doc.Summary)
	if doc.Tags == nil {
		doc.Tags = []string{}
	} else {
		doc.Tags = normalizeTags(doc.Tags)
	}
	if doc.UpdatedBy == "" {
		doc.UpdatedBy = "user"
	}
	if doc.CreatedAt.IsZero() {
		doc.CreatedAt = modTime.UTC()
	}
	if doc.UpdatedAt.IsZero() {
		doc.UpdatedAt = doc.CreatedAt
	}
	doc.Chars = utf8.RuneCountInString(doc.Content)
	doc.Excerpt = computeExcerpt(doc.Content, 110)
	return doc
}

func findFrontmatterEnd(rest string) int {
	// Match "\n---" followed by '\n' or end of string.
	offset := 0
	for {
		idx := strings.Index(rest[offset:], "\n---")
		if idx < 0 {
			return -1
		}
		abs := offset + idx
		after := abs + 4
		if after == len(rest) || rest[after] == '\n' {
			return abs
		}
		offset = after
	}
}

func renderKnowledgeDoc(doc KnowledgeDoc) ([]byte, error) {
	fm, err := yaml.Marshal(&doc.KnowledgeMeta)
	if err != nil {
		return nil, err
	}
	body := strings.ReplaceAll(doc.Content, "\r\n", "\n")
	body = strings.TrimRight(body, "\n")
	if body == "" {
		return []byte(fmt.Sprintf("---\n%s\n---\n", strings.TrimSpace(string(fm)))), nil
	}
	return []byte(fmt.Sprintf("---\n%s\n---\n\n%s\n", strings.TrimSpace(string(fm)), body)), nil
}

func (s *KnowledgeStore) loadAllLocked() ([]KnowledgeDoc, error) {
	entries, err := os.ReadDir(s.Dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	docs := make([]KnowledgeDoc, 0, len(entries))
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".md") {
			continue
		}
		id := strings.TrimSuffix(e.Name(), ".md")
		if !validKnowledgeID(id) {
			continue
		}
		raw, err := os.ReadFile(filepath.Join(s.Dir, e.Name()))
		if err != nil {
			continue
		}
		mod := time.Now().UTC()
		if info, err := e.Info(); err == nil {
			mod = info.ModTime().UTC()
		}
		docs = append(docs, parseKnowledgeDoc(id, string(raw), mod))
	}
	sort.Slice(docs, func(i, j int) bool {
		if !docs[i].UpdatedAt.Equal(docs[j].UpdatedAt) {
			return docs[i].UpdatedAt.After(docs[j].UpdatedAt)
		}
		return docs[i].Title < docs[j].Title
	})
	return docs, nil
}

func (s *KnowledgeStore) findDocLocked(idOrTitle string) (KnowledgeDoc, error) {
	key := strings.TrimSpace(idOrTitle)
	if key == "" {
		return KnowledgeDoc{}, ErrKnowledgeNotFound
	}
	if validKnowledgeID(key) {
		p := s.docPath(key)
		if raw, err := os.ReadFile(p); err == nil {
			mod := time.Now().UTC()
			if st, err := os.Stat(p); err == nil {
				mod = st.ModTime().UTC()
			}
			return parseKnowledgeDoc(key, string(raw), mod), nil
		}
	}
	docs, err := s.loadAllLocked()
	if err != nil {
		return KnowledgeDoc{}, err
	}
	// 1. Exact ID or exact title (case-insensitive)
	lk := strings.ToLower(key)
	var titleHits []KnowledgeDoc
	var partialIDHits []KnowledgeDoc
	for _, d := range docs {
		if d.ID == key {
			return d, nil
		}
		if strings.ToLower(d.Title) == lk {
			titleHits = append(titleHits, d)
		}
		if strings.HasPrefix(d.ID, key) || strings.HasSuffix(d.ID, key) {
			partialIDHits = append(partialIDHits, d)
		}
	}
	if len(titleHits) == 1 {
		return titleHits[0], nil
	}
	if len(partialIDHits) == 1 {
		return partialIDHits[0], nil
	}
	if len(titleHits) > 1 {
		return KnowledgeDoc{}, fmt.Errorf("找到多篇同名文档「%s」，请传具体文档 ID", key)
	}
	return KnowledgeDoc{}, fmt.Errorf("%w：%s", ErrKnowledgeNotFound, key)
}

func validateDraft(d *KnowledgeDraft, requireContent bool) error {
	d.Title = cleanSingleLine(d.Title)
	d.Category = cleanSingleLine(d.Category)
	d.Summary = cleanSingleLine(d.Summary)
	d.Tags = normalizeTags(d.Tags)
	d.Content = strings.ReplaceAll(d.Content, "\r\n", "\n")
	if d.Title == "" || utf8.RuneCountInString(d.Title) > KnowledgeMaxTitleRunes {
		return fmt.Errorf("标题不能为空且最多 %d 字", KnowledgeMaxTitleRunes)
	}
	if utf8.RuneCountInString(d.Category) > KnowledgeMaxCategoryRunes {
		return fmt.Errorf("分类最多 %d 字", KnowledgeMaxCategoryRunes)
	}
	if utf8.RuneCountInString(d.Summary) > KnowledgeMaxSummaryRunes {
		return fmt.Errorf("摘要最多 %d 字", KnowledgeMaxSummaryRunes)
	}
	if requireContent && strings.TrimSpace(d.Content) == "" {
		return errors.New("正文不能为空")
	}
	if utf8.RuneCountInString(d.Content) > KnowledgeMaxContentRunes {
		return fmt.Errorf("单篇文档正文最多 %d 字", KnowledgeMaxContentRunes)
	}
	if d.UpdatedBy != "bot" {
		d.UpdatedBy = "user"
	}
	return nil
}

// List returns filtered metadata sorted by UpdatedAt desc, plus all distinct categories.
func (s *KnowledgeStore) List(query, category, tag string) (KnowledgeListResult, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	docs, err := s.loadAllLocked()
	if err != nil {
		return KnowledgeListResult{}, err
	}
	q := strings.ToLower(strings.TrimSpace(query))
	cat := strings.ToLower(strings.TrimSpace(category))
	tg := strings.ToLower(strings.TrimSpace(tag))

	catSet := map[string]bool{}
	var categories []string
	totalChars := 0
	for _, d := range docs {
		totalChars += d.Chars
		if d.Category != "" && !catSet[d.Category] {
			catSet[d.Category] = true
			categories = append(categories, d.Category)
		}
	}
	sort.Strings(categories)
	if categories == nil {
		categories = []string{}
	}

	items := make([]KnowledgeMeta, 0, len(docs))
	for _, d := range docs {
		if cat != "" && strings.ToLower(d.Category) != cat {
			continue
		}
		if tg != "" {
			matchedTag := false
			for _, t := range d.Tags {
				if strings.ToLower(t) == tg {
					matchedTag = true
					break
				}
			}
			if !matchedTag {
				continue
			}
		}
		if q != "" {
			hay := strings.ToLower(d.Title + "\n" + d.Category + "\n" + strings.Join(d.Tags, " ") + "\n" + d.Summary + "\n" + d.Content)
			if !strings.Contains(hay, q) {
				continue
			}
		}
		items = append(items, d.KnowledgeMeta)
	}
	return KnowledgeListResult{
		Items:      items,
		Categories: categories,
		Total:      len(docs),
		TotalChars: totalChars,
	}, nil
}

// Get reads a full document by ID (or unique title/ID suffix).
func (s *KnowledgeStore) Get(idOrTitle string) (KnowledgeDoc, error) {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.findDocLocked(idOrTitle)
}

// ReadChunk reads a rune-paginated slice of a document for on-demand AI retrieval.
func (s *KnowledgeStore) ReadChunk(idOrTitle string, offset, limit int) (KnowledgeChunk, error) {
	doc, err := s.Get(idOrTitle)
	if err != nil {
		return KnowledgeChunk{}, err
	}
	if offset < 0 {
		offset = 0
	}
	if limit <= 0 {
		limit = KnowledgeDefaultReadLimit
	}
	if limit > KnowledgeMaxReadLimit {
		limit = KnowledgeMaxReadLimit
	}
	runes := []rune(doc.Content)
	total := len(runes)
	if offset > total {
		offset = total
	}
	end := offset + limit
	if end > total {
		end = total
	}
	chunk := KnowledgeChunk{
		KnowledgeMeta: doc.KnowledgeMeta,
		Content:       string(runes[offset:end]),
		Offset:        offset,
		ReturnedChars: end - offset,
		TotalChars:    total,
		HasMore:       end < total,
	}
	if chunk.HasMore {
		chunk.NextOffset = end
	}
	return chunk, nil
}

// Search performs ranked substring search across titles, categories, tags, summaries, and bodies.
func (s *KnowledgeStore) Search(query, category, tag string, limit int) ([]KnowledgeSearchHit, error) {
	q := strings.TrimSpace(query)
	if q == "" {
		return nil, errors.New("搜索关键词不能为空")
	}
	if limit <= 0 || limit > 30 {
		limit = 10
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	docs, err := s.loadAllLocked()
	if err != nil {
		return nil, err
	}
	cat := strings.ToLower(strings.TrimSpace(category))
	tg := strings.ToLower(strings.TrimSpace(tag))
	terms := strings.Fields(strings.ToLower(q))
	fullLower := strings.ToLower(q)

	var hits []KnowledgeSearchHit
	for _, d := range docs {
		if cat != "" && strings.ToLower(d.Category) != cat {
			continue
		}
		if tg != "" {
			hasTag := false
			for _, t := range d.Tags {
				if strings.ToLower(t) == tg {
					hasTag = true
					break
				}
			}
			if !hasTag {
				continue
			}
		}
		lt := strings.ToLower(d.Title)
		lc := strings.ToLower(d.Category)
		ltags := strings.ToLower(strings.Join(d.Tags, " "))
		ls := strings.ToLower(d.Summary)
		lb := strings.ToLower(d.Content)
		all := lt + "\n" + lc + "\n" + ltags + "\n" + ls + "\n" + lb

		matchedAll := true
		score := 0
		if strings.Contains(lt, fullLower) {
			score += 30
		}
		if strings.Contains(lb, fullLower) {
			score += 10
		}
		for _, term := range terms {
			if !strings.Contains(all, term) {
				matchedAll = false
				break
			}
			if strings.Contains(lt, term) {
				score += 12
			}
			if strings.Contains(lc, term) || strings.Contains(ltags, term) {
				score += 8
			}
			if strings.Contains(ls, term) {
				score += 6
			}
			if strings.Contains(lb, term) {
				score += 4
			}
		}
		if !matchedAll || score == 0 {
			continue
		}
		snip := buildSnippet(d.Content, terms[0], 70)
		if snip == "" {
			snip = d.EffectiveSummary()
		}
		hits = append(hits, KnowledgeSearchHit{
			KnowledgeMeta: d.KnowledgeMeta,
			Snippet:       snip,
			Score:         score,
		})
	}
	sort.Slice(hits, func(i, j int) bool {
		if hits[i].Score != hits[j].Score {
			return hits[i].Score > hits[j].Score
		}
		return hits[i].UpdatedAt.After(hits[j].UpdatedAt)
	})
	if len(hits) > limit {
		hits = hits[:limit]
	}
	return hits, nil
}

func buildSnippet(content, term string, radius int) string {
	if strings.TrimSpace(content) == "" {
		return ""
	}
	lower := strings.ToLower(content)
	idx := strings.Index(lower, strings.ToLower(term))
	if idx < 0 {
		return computeExcerpt(content, radius*2)
	}
	runes := []rune(content)
	at := utf8.RuneCountInString(content[:idx])
	tLen := utf8.RuneCountInString(term)
	from := max(0, at-radius)
	to := min(len(runes), at+tLen+radius)
	seg := cleanSingleLine(string(runes[from:to]))
	if from > 0 {
		seg = "…" + seg
	}
	if to < len(runes) {
		seg += "…"
	}
	return seg
}

// Create always creates a new document with a fresh kb_* ID.
func (s *KnowledgeStore) Create(d KnowledgeDraft) (KnowledgeDoc, error) {
	if err := validateDraft(&d, false); err != nil {
		return KnowledgeDoc{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	existing, err := s.loadAllLocked()
	if err != nil {
		return KnowledgeDoc{}, err
	}
	if len(existing) >= KnowledgeMaxDocs {
		return KnowledgeDoc{}, fmt.Errorf("资料库文档数已达上限（%d 篇），请先清理旧文档", KnowledgeMaxDocs)
	}
	id := newKnowledgeID()
	for slices.ContainsFunc(existing, func(x KnowledgeDoc) bool { return x.ID == id }) {
		id = newKnowledgeID()
	}
	now := time.Now().UTC()
	doc := KnowledgeDoc{
		KnowledgeMeta: KnowledgeMeta{
			ID:        id,
			Title:     d.Title,
			Category:  d.Category,
			Tags:      d.Tags,
			Summary:   d.Summary,
			UpdatedBy: d.UpdatedBy,
			CreatedAt: now,
			UpdatedAt: now,
			Chars:     utf8.RuneCountInString(d.Content),
			Excerpt:   computeExcerpt(d.Content, 110),
		},
		Content: d.Content,
	}
	if err := s.writeDocLocked(doc); err != nil {
		return KnowledgeDoc{}, err
	}
	return doc, nil
}

// Update replaces an existing document by exact ID.
func (s *KnowledgeStore) Update(id string, d KnowledgeDraft) (KnowledgeDoc, error) {
	id = strings.TrimSpace(id)
	if !validKnowledgeID(id) {
		return KnowledgeDoc{}, ErrKnowledgeNotFound
	}
	if err := validateDraft(&d, false); err != nil {
		return KnowledgeDoc{}, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	prev, err := s.findDocLocked(id)
	if err != nil {
		return KnowledgeDoc{}, ErrKnowledgeNotFound
	}
	if prev.ID != id {
		return KnowledgeDoc{}, ErrKnowledgeNotFound
	}
	content := d.Content
	if strings.EqualFold(strings.TrimSpace(d.Mode), "append") {
		if strings.TrimSpace(prev.Content) == "" {
			content = d.Content
		} else {
			content = strings.TrimRight(prev.Content, "\n") + "\n\n" + strings.TrimLeft(d.Content, "\n")
		}
		if utf8.RuneCountInString(content) > KnowledgeMaxContentRunes {
			return KnowledgeDoc{}, fmt.Errorf("追加后超出单篇文档字数上限（%d 字）", KnowledgeMaxContentRunes)
		}
	}
	doc := KnowledgeDoc{
		KnowledgeMeta: KnowledgeMeta{
			ID:        prev.ID,
			Title:     d.Title,
			Category:  d.Category,
			Tags:      d.Tags,
			Summary:   d.Summary,
			UpdatedBy: d.UpdatedBy,
			CreatedAt: prev.CreatedAt,
			UpdatedAt: time.Now().UTC(),
			Chars:     utf8.RuneCountInString(content),
			Excerpt:   computeExcerpt(content, 110),
		},
		Content: content,
	}
	if err := s.writeDocLocked(doc); err != nil {
		return KnowledgeDoc{}, err
	}
	return doc, nil
}

// Upsert is designed for AI `kb_write`:
//   - If ID is provided, updates that document (supports mode="replace"|"append").
//   - If ID is empty and an existing document matches Title (case-insensitive, unique), updates it.
//   - Otherwise creates a new document.
func (s *KnowledgeStore) Upsert(d KnowledgeDraft) (KnowledgeDoc, bool, error) {
	if err := validateDraft(&d, true); err != nil {
		return KnowledgeDoc{}, false, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()

	var target *KnowledgeDoc
	if id := strings.TrimSpace(d.ID); id != "" {
		found, err := s.findDocLocked(id)
		if err != nil {
			return KnowledgeDoc{}, false, err
		}
		target = &found
	} else {
		docs, err := s.loadAllLocked()
		if err != nil {
			return KnowledgeDoc{}, false, err
		}
		lt := strings.ToLower(d.Title)
		var matches []KnowledgeDoc
		for _, doc := range docs {
			if strings.ToLower(doc.Title) == lt {
				matches = append(matches, doc)
			}
		}
		if len(matches) == 1 {
			target = &matches[0]
		}
	}

	now := time.Now().UTC()
	if target != nil {
		content := d.Content
		if strings.EqualFold(strings.TrimSpace(d.Mode), "append") {
			if strings.TrimSpace(target.Content) != "" {
				content = strings.TrimRight(target.Content, "\n") + "\n\n" + strings.TrimLeft(d.Content, "\n")
			}
			if utf8.RuneCountInString(content) > KnowledgeMaxContentRunes {
				return KnowledgeDoc{}, false, fmt.Errorf("追加后超出单篇文档字数上限（%d 字）", KnowledgeMaxContentRunes)
			}
		}
		category := d.Category
		if category == "" {
			category = target.Category
		}
		tags := d.Tags
		if len(tags) == 0 {
			tags = target.Tags
		}
		summary := d.Summary
		if summary == "" {
			summary = target.Summary
		}
		doc := KnowledgeDoc{
			KnowledgeMeta: KnowledgeMeta{
				ID:        target.ID,
				Title:     d.Title,
				Category:  category,
				Tags:      tags,
				Summary:   summary,
				UpdatedBy: d.UpdatedBy,
				CreatedAt: target.CreatedAt,
				UpdatedAt: now,
				Chars:     utf8.RuneCountInString(content),
				Excerpt:   computeExcerpt(content, 110),
			},
			Content: content,
		}
		if err := s.writeDocLocked(doc); err != nil {
			return KnowledgeDoc{}, false, err
		}
		return doc, false, nil
	}

	existing, err := s.loadAllLocked()
	if err != nil {
		return KnowledgeDoc{}, false, err
	}
	if len(existing) >= KnowledgeMaxDocs {
		return KnowledgeDoc{}, false, fmt.Errorf("资料库文档数已达上限（%d 篇），请先清理旧文档", KnowledgeMaxDocs)
	}
	id := newKnowledgeID()
	for slices.ContainsFunc(existing, func(x KnowledgeDoc) bool { return x.ID == id }) {
		id = newKnowledgeID()
	}
	doc := KnowledgeDoc{
		KnowledgeMeta: KnowledgeMeta{
			ID:        id,
			Title:     d.Title,
			Category:  d.Category,
			Tags:      d.Tags,
			Summary:   d.Summary,
			UpdatedBy: d.UpdatedBy,
			CreatedAt: now,
			UpdatedAt: now,
			Chars:     utf8.RuneCountInString(d.Content),
			Excerpt:   computeExcerpt(d.Content, 110),
		},
		Content: d.Content,
	}
	if err := s.writeDocLocked(doc); err != nil {
		return KnowledgeDoc{}, false, err
	}
	return doc, true, nil
}

// Delete removes a knowledge document by ID (or unique title).
func (s *KnowledgeStore) Delete(idOrTitle string) (KnowledgeMeta, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	doc, err := s.findDocLocked(idOrTitle)
	if err != nil {
		return KnowledgeMeta{}, err
	}
	if err := os.Remove(s.docPath(doc.ID)); err != nil {
		if errors.Is(err, os.ErrNotExist) {
			return KnowledgeMeta{}, ErrKnowledgeNotFound
		}
		return KnowledgeMeta{}, err
	}
	return doc.KnowledgeMeta, nil
}

func (s *KnowledgeStore) writeDocLocked(doc KnowledgeDoc) error {
	if err := os.MkdirAll(s.Dir, 0o700); err != nil {
		return err
	}
	raw, err := renderKnowledgeDoc(doc)
	if err != nil {
		return err
	}
	return atomicfile.Write(s.docPath(doc.ID), raw, 0o600)
}

// BriefIndex renders a compact, strictly bounded catalog of the Bot's knowledge base
// so the model knows what exists and can call kb_read / kb_search on demand without
// bloating context with full document bodies.
func (s *KnowledgeStore) BriefIndex(maxItems, maxRunes int) string {
	if s == nil {
		return ""
	}
	if maxItems <= 0 {
		maxItems = 30
	}
	if maxRunes <= 0 {
		maxRunes = 1800
	}
	res, err := s.List("", "", "")
	if err != nil || len(res.Items) == 0 {
		return ""
	}
	var sb strings.Builder
	fmt.Fprintf(&sb, "资料库（本 Bot 专属，共 %d 篇；正文未展开，用到时请用 kb_read / kb_search 按需查阅，可用 kb_write / kb_delete 维护）：\n", res.Total)
	shown := 0
	for _, m := range res.Items {
		if shown >= maxItems {
			break
		}
		var line strings.Builder
		fmt.Fprintf(&line, "- %s", m.ID)
		if m.Category != "" {
			fmt.Fprintf(&line, " [%s]", m.Category)
		}
		fmt.Fprintf(&line, " 「%s」(%d字)", m.Title, m.Chars)
		if sum := m.EffectiveSummary(); sum != "" {
			fmt.Fprintf(&line, " — %s", truncateRunes(sum, 60))
		}
		line.WriteByte('\n')
		if utf8.RuneCountInString(sb.String())+utf8.RuneCountInString(line.String()) > maxRunes {
			break
		}
		sb.WriteString(line.String())
		shown++
	}
	if shown < res.Total {
		fmt.Fprintf(&sb, "…还有 %d 篇文档未列出，请用 kb_list 或 kb_search 查找。\n", res.Total-shown)
	}
	return strings.TrimSpace(sb.String())
}
