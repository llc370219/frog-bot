package agy

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"unicode/utf8"
)

// DirShortcut 表示远程文件夹选择器里的快捷入口或自动发现的项目仓库。
type DirShortcut struct {
	Name          string `json:"name"`
	Path          string `json:"path"`
	Kind          string `json:"kind"` // "home" | "workspace" | "shortcut" | "drive" | "git"
	AlreadyLinked bool   `json:"already_linked,omitempty"`
}

// DirBrowseEntry 表示某个宿主机目录下的单个子文件夹。
type DirBrowseEntry struct {
	Name          string `json:"name"`
	Path          string `json:"path"`
	IsGit         bool   `json:"is_git,omitempty"`
	AlreadyLinked bool   `json:"already_linked,omitempty"`
	Hidden        bool   `json:"hidden,omitempty"`
}

// DirBrowseResult 是宿主机远程目录浏览接口的返回结构。
type DirBrowseResult struct {
	Path          string           `json:"path"`
	Parent        string           `json:"parent"`
	Home          string           `json:"home,omitempty"`
	ProjectsRoot  string           `json:"projects_root,omitempty"`
	CanSelect     bool             `json:"can_select"`
	AlreadyLinked bool             `json:"already_linked,omitempty"`
	IsGit         bool             `json:"is_git,omitempty"`
	Shortcuts     []DirShortcut    `json:"shortcuts,omitempty"`
	Discovered    []DirShortcut    `json:"discovered,omitempty"`
	Entries       []DirBrowseEntry `json:"entries"`
}

const maxBrowseEntries = 500

// BrowseDirs 列出宿主机指定路径下的子文件夹，用于移动端 / 远程客户端图形化选择已有项目目录。
// 只返回目录元信息，不读取任何文件内容，且禁止进入 frog 自身的 dataDir。
func (h *Hub) BrowseDirs(rawPath string, showHidden bool, includeDiscover bool) (DirBrowseResult, error) {
	homeDir, _ := os.UserHomeDir()
	if homeDir != "" {
		homeDir = realOrClean(homeDir)
	}
	projRoot := realOrClean(h.projRoot)
	dataDir := realOrClean(h.dataDir)

	linkedKeys := h.linkedProjectKeys()

	rawPath = strings.TrimSpace(rawPath)
	isInitial := rawPath == ""

	// Windows 盘符根列表视图
	if runtime.GOOS == "windows" && strings.EqualFold(rawPath, "drives") {
		drives := listWindowsDrives(linkedKeys)
		entries := make([]DirBrowseEntry, 0, len(drives))
		for _, d := range drives {
			entries = append(entries, DirBrowseEntry{
				Name:          d.Name,
				Path:          d.Path,
				AlreadyLinked: d.AlreadyLinked,
			})
		}
		res := DirBrowseResult{
			Path:         "",
			Parent:       "",
			Home:         homeDir,
			ProjectsRoot: projRoot,
			CanSelect:    false,
			Shortcuts:    buildDirShortcuts(homeDir, projRoot, dataDir, linkedKeys),
			Entries:      entries,
		}
		if includeDiscover {
			res.Discovered = discoverGitRepos(homeDir, projRoot, dataDir, linkedKeys)
		}
		return res, nil
	}

	target := rawPath
	if target == "" {
		if homeDir != "" {
			target = homeDir
		} else {
			target = projRoot
		}
	} else if target == "~" || strings.HasPrefix(target, "~/") || strings.HasPrefix(target, `~\`) {
		if homeDir != "" {
			rest := strings.TrimPrefix(target, "~")
			rest = strings.TrimLeft(rest, `/\`)
			if rest == "" {
				target = homeDir
			} else {
				target = filepath.Join(homeDir, rest)
			}
		}
	}

	abs, err := filepath.Abs(target)
	if err != nil {
		return DirBrowseResult{}, fmt.Errorf("目录路径无效：%w", err)
	}
	target = realOrClean(abs)

	if isWithinDir(target, dataDir) {
		return DirBrowseResult{}, errors.New("不能浏览 frog 自身的数据目录")
	}

	st, err := os.Stat(target)
	if err != nil {
		if os.IsPermission(err) {
			return DirBrowseResult{}, errors.New("没有权限访问该目录")
		}
		return DirBrowseResult{}, errors.New("目录不存在")
	}
	if !st.IsDir() {
		return DirBrowseResult{}, errors.New("指定路径不是文件夹")
	}

	dirEntries, err := os.ReadDir(target)
	if err != nil {
		if os.IsPermission(err) {
			return DirBrowseResult{}, errors.New("系统未授权访问此目录，请换一个目录或在宿主机系统设置中授权")
		}
		return DirBrowseResult{}, fmt.Errorf("无法读取目录：%w", err)
	}

	out := make([]DirBrowseEntry, 0, len(dirEntries))
	for _, de := range dirEntries {
		name := de.Name()
		if name == "" || name == "." || name == ".." {
			continue
		}
		hidden := strings.HasPrefix(name, ".")
		if hidden && !showHidden {
			continue
		}
		if name == ".git" {
			continue
		}
		full := filepath.Join(target, name)
		isDir := de.IsDir()
		if !isDir && de.Type()&os.ModeSymlink != 0 {
			if info, statErr := os.Stat(full); statErr == nil && info.IsDir() {
				isDir = true
			}
		}
		if !isDir {
			continue
		}
		resolved := realOrClean(full)
		if isWithinDir(resolved, dataDir) {
			continue
		}
		out = append(out, DirBrowseEntry{
			Name:          name,
			Path:          full,
			IsGit:         hasGitDir(full),
			AlreadyLinked: linkedKeys[pathMatchKey(resolved)],
			Hidden:        hidden,
		})
	}

	sort.Slice(out, func(i, j int) bool {
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	if len(out) > maxBrowseEntries {
		out = out[:maxBrowseEntries]
	}

	parent := parentBrowsePath(target)
	res := DirBrowseResult{
		Path:          target,
		Parent:        parent,
		Home:          homeDir,
		ProjectsRoot:  projRoot,
		CanSelect:     !isWithinDir(target, dataDir),
		AlreadyLinked: linkedKeys[pathMatchKey(target)],
		IsGit:         hasGitDir(target),
		Shortcuts:     buildDirShortcuts(homeDir, projRoot, dataDir, linkedKeys),
		Entries:       out,
	}
	if isInitial || includeDiscover {
		res.Discovered = discoverGitRepos(homeDir, projRoot, dataDir, linkedKeys)
	}
	return res, nil
}

// CreateSubDir 在宿主机指定目录下新建一个子文件夹，便于选目录时原地建新项目文件夹。
func (h *Hub) CreateSubDir(parentPath, name string) (DirBrowseEntry, error) {
	parentPath = strings.TrimSpace(parentPath)
	name = strings.TrimSpace(name)
	if parentPath == "" {
		return DirBrowseEntry{}, errors.New("缺少父目录路径")
	}
	if name == "" || name == "." || name == ".." || strings.ContainsAny(name, `/\`) || utf8.RuneCountInString(name) > 64 {
		return DirBrowseEntry{}, errors.New("文件夹名称无效（1～64 字符，不能包含路径分隔符）")
	}

	homeDir, _ := os.UserHomeDir()
	if (parentPath == "~" || strings.HasPrefix(parentPath, "~/") || strings.HasPrefix(parentPath, `~\`)) && homeDir != "" {
		rest := strings.TrimLeft(strings.TrimPrefix(parentPath, "~"), `/\`)
		if rest == "" {
			parentPath = homeDir
		} else {
			parentPath = filepath.Join(homeDir, rest)
		}
	}

	absParent, err := filepath.Abs(parentPath)
	if err != nil {
		return DirBrowseEntry{}, fmt.Errorf("父目录路径无效：%w", err)
	}
	parent := realOrClean(absParent)
	dataDir := realOrClean(h.dataDir)
	if isWithinDir(parent, dataDir) {
		return DirBrowseEntry{}, errors.New("不能在 frog 数据目录内创建文件夹")
	}
	st, err := os.Stat(parent)
	if err != nil || !st.IsDir() {
		return DirBrowseEntry{}, errors.New("父目录不存在")
	}

	child := filepath.Join(parent, name)
	if !isWithinDir(filepath.Clean(child), parent) || isWithinDir(realOrClean(child), dataDir) {
		return DirBrowseEntry{}, errors.New("目标文件夹路径无效")
	}
	if err := os.Mkdir(child, 0o755); err != nil {
		if !os.IsExist(err) {
			if os.IsPermission(err) {
				return DirBrowseEntry{}, errors.New("没有权限在此目录创建文件夹")
			}
			return DirBrowseEntry{}, fmt.Errorf("创建文件夹失败：%w", err)
		}
		if cst, serr := os.Stat(child); serr != nil || !cst.IsDir() {
			return DirBrowseEntry{}, errors.New("同名文件已存在")
		}
	}

	linkedKeys := h.linkedProjectKeys()
	resolved := realOrClean(child)
	return DirBrowseEntry{
		Name:          name,
		Path:          child,
		IsGit:         hasGitDir(child),
		AlreadyLinked: linkedKeys[pathMatchKey(resolved)],
		Hidden:        strings.HasPrefix(name, "."),
	}, nil
}

func (h *Hub) linkedProjectKeys() map[string]bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	keys := make(map[string]bool, len(h.projects))
	for _, p := range h.projects {
		if k := pathMatchKey(p.Path); k != "" {
			keys[k] = true
		}
	}
	return keys
}

func hasGitDir(dir string) bool {
	_, err := os.Stat(filepath.Join(dir, ".git"))
	return err == nil
}

func parentBrowsePath(p string) string {
	p = filepath.Clean(p)
	parent := filepath.Dir(p)
	if parent == p {
		if runtime.GOOS == "windows" {
			return "drives"
		}
		return ""
	}
	return parent
}

func buildDirShortcuts(homeDir, projRoot, dataDir string, linkedKeys map[string]bool) []DirShortcut {
	seen := map[string]bool{}
	var out []DirShortcut
	add := func(name, p, kind string) {
		if p == "" {
			return
		}
		resolved := realOrClean(p)
		if isWithinDir(resolved, dataDir) {
			return
		}
		key := pathMatchKey(resolved)
		if key == "" || seen[key] {
			return
		}
		if st, err := os.Stat(resolved); err != nil || !st.IsDir() {
			return
		}
		seen[key] = true
		out = append(out, DirShortcut{
			Name:          name,
			Path:          resolved,
			Kind:          kind,
			AlreadyLinked: linkedKeys[key],
		})
	}

	if homeDir != "" {
		add("主目录 (~)", homeDir, "home")
		for _, sub := range []struct {
			label string
			dir   string
		}{
			{"Projects", "Projects"},
			{"Code", "Code"},
			{"Developer", "Developer"},
			{"workspace", "workspace"},
			{"work", "work"},
			{"src", "src"},
			{"桌面", "Desktop"},
			{"文稿", "Documents"},
		} {
			add(sub.label, filepath.Join(homeDir, sub.dir), "shortcut")
		}
	}
	if projRoot != "" {
		add("托管工作区", projRoot, "workspace")
	}
	if runtime.GOOS == "windows" {
		for _, d := range listWindowsDrives(linkedKeys) {
			key := pathMatchKey(d.Path)
			if !seen[key] {
				seen[key] = true
				out = append(out, d)
			}
		}
	} else {
		add("/", "/", "drive")
	}
	return out
}

func listWindowsDrives(linkedKeys map[string]bool) []DirShortcut {
	var out []DirShortcut
	for c := 'A'; c <= 'Z'; c++ {
		p := fmt.Sprintf("%c:\\", c)
		if st, err := os.Stat(p); err == nil && st.IsDir() {
			out = append(out, DirShortcut{
				Name:          fmt.Sprintf("%c:", c),
				Path:          p,
				Kind:          "drive",
				AlreadyLinked: linkedKeys[pathMatchKey(p)],
			})
		}
	}
	return out
}

// discoverGitRepos 浅层扫描宿主机常见开发目录，快速发现本地 Git 仓库以便一键关联。
func discoverGitRepos(homeDir, projRoot, dataDir string, linkedKeys map[string]bool) []DirShortcut {
	const maxDiscovered = 24
	seen := map[string]bool{}
	var out []DirShortcut

	scanRoots := make([]string, 0, 10)
	if homeDir != "" {
		scanRoots = append(scanRoots, homeDir)
		for _, sub := range []string{"Projects", "projects", "Code", "code", "Developer", "workspace", "Workspace", "work", "src", "repos", "dev", "github"} {
			p := filepath.Join(homeDir, sub)
			if st, err := os.Stat(p); err == nil && st.IsDir() {
				scanRoots = append(scanRoots, p)
			}
		}
	}
	if projRoot != "" {
		scanRoots = append(scanRoots, projRoot)
	}

	rootSeen := map[string]bool{}
	for _, root := range scanRoots {
		if len(out) >= maxDiscovered {
			break
		}
		resolvedRoot := realOrClean(root)
		rk := pathMatchKey(resolvedRoot)
		if rk == "" || rootSeen[rk] || isWithinDir(resolvedRoot, dataDir) {
			continue
		}
		rootSeen[rk] = true

		entries, err := os.ReadDir(resolvedRoot)
		if err != nil {
			continue
		}
		for _, de := range entries {
			if len(out) >= maxDiscovered {
				break
			}
			name := de.Name()
			if strings.HasPrefix(name, ".") || name == "Library" || name == "Applications" || name == "node_modules" {
				continue
			}
			if !de.IsDir() {
				continue
			}
			full := filepath.Join(resolvedRoot, name)
			resolved := realOrClean(full)
			if isWithinDir(resolved, dataDir) {
				continue
			}
			key := pathMatchKey(resolved)
			if key == "" || seen[key] {
				continue
			}
			if hasGitDir(full) {
				seen[key] = true
				out = append(out, DirShortcut{
					Name:          name,
					Path:          resolved,
					Kind:          "git",
					AlreadyLinked: linkedKeys[key],
				})
			}
		}
	}

	sort.Slice(out, func(i, j int) bool {
		if out[i].AlreadyLinked != out[j].AlreadyLinked {
			return !out[i].AlreadyLinked
		}
		return strings.ToLower(out[i].Name) < strings.ToLower(out[j].Name)
	})
	return out
}
