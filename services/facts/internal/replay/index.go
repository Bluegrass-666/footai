package replay

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

// ScriptIndex 把场次映射到仓库内的回放脚本。
//
// 合同（openspec: replay-control）：调用方只提供 match_id，脚本路径由服务端解析；
// 只接受 fixtures 根目录下的 `<dir>/events.json`，符号链接逃出根目录的一律忽略。
type ScriptIndex struct {
	root    string
	byMatch map[string]string
}

// LoadScriptIndex 扫描 root 下的 `*/events.json` 并按脚本里的 match_external_id 建索引。
//
// 解析失败的脚本不会进入索引：宁可在启动时少一场，也不要在请求时才发现脚本非法。
func LoadScriptIndex(root string) (*ScriptIndex, error) {
	abs, err := filepath.Abs(root)
	if err != nil {
		return nil, fmt.Errorf("解析 fixtures 根目录失败: %w", err)
	}
	realRoot, err := filepath.EvalSymlinks(abs)
	if err != nil {
		return nil, fmt.Errorf("fixtures 根目录不可用: %w", err)
	}
	info, err := os.Stat(realRoot)
	if err != nil || !info.IsDir() {
		return nil, fmt.Errorf("fixtures 根目录不是目录: %s", realRoot)
	}

	dirs, err := os.ReadDir(realRoot)
	if err != nil {
		return nil, fmt.Errorf("读取 fixtures 目录失败: %w", err)
	}

	idx := &ScriptIndex{root: realRoot, byMatch: map[string]string{}}
	for _, d := range dirs {
		if !d.IsDir() {
			continue
		}
		candidate := filepath.Join(realRoot, d.Name(), "events.json")
		real, err := filepath.EvalSymlinks(candidate)
		if err != nil {
			continue
		}
		if !within(realRoot, real) {
			continue
		}
		raw, err := os.ReadFile(real)
		if err != nil {
			continue
		}
		script, _, err := Parse(raw)
		if err != nil {
			continue
		}
		idx.byMatch[script.MatchExternalID] = real
	}
	return idx, nil
}

// Lookup 返回某场次对应的脚本绝对路径。
func (i *ScriptIndex) Lookup(matchID string) (string, bool) {
	if i == nil {
		return "", false
	}
	p, ok := i.byMatch[matchID]
	return p, ok
}

// Root 返回索引所在的 fixtures 根目录，便于日志排查。
func (i *ScriptIndex) Root() string {
	if i == nil {
		return ""
	}
	return i.root
}

// within 报告 path 是否仍在 root 之内（不跟随已解析的符号链接逃逸）。
func within(root, path string) bool {
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return false
	}
	return rel != "." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)) && rel != ".."
}
