package classify

import (
	"path/filepath"
	"sort"
	"strings"

	"github.com/chenlei/gogo/scanner/internal/types"
)

// CategoryForExt maps file extension to a human category (同类).
func CategoryForExt(ext string) string {
	e := strings.ToLower(ext)
	if e != "" && e[0] != '.' {
		e = "." + e
	}
	switch e {
	case ".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".heif", ".tiff", ".bmp", ".svg", ".raw", ".cr2", ".nef":
		return "image"
	case ".mp4", ".mov", ".m4v", ".avi", ".mkv", ".webm", ".wmv":
		return "video"
	case ".mp3", ".aac", ".wav", ".flac", ".m4a", ".aiff", ".ogg":
		return "audio"
	case ".pdf", ".doc", ".docx", ".xls", ".xlsx", ".ppt", ".pptx", ".rtf", ".pages", ".numbers", ".key":
		return "document"
	case ".txt", ".md", ".markdown", ".csv", ".json", ".xml", ".yaml", ".yml", ".toml", ".log":
		return "text"
	case ".swift", ".go", ".py", ".js", ".ts", ".tsx", ".jsx", ".java", ".kt", ".rs", ".c", ".cpp", ".h", ".m", ".mm", ".rb", ".php", ".sh", ".zsh":
		return "code"
	case ".zip", ".rar", ".7z", ".tar", ".gz", ".bz2", ".dmg", ".pkg", ".iso":
		return "archive"
	case ".app", ".ipa", ".apk":
		return "app"
	case ".ttf", ".otf", ".woff", ".woff2":
		return "font"
	default:
		if e == "" {
			return "other"
		}
		return "other"
	}
}

func Annotate(files []types.FileEntry) {
	for i := range files {
		if files[i].IsDir {
			files[i].Category = "folder"
			continue
		}
		files[i].Category = CategoryForExt(files[i].Ext)
	}
}

// GroupByCategory returns groups; optional filter keeps one category.
// Directories are omitted (use name mode to find folders).
func GroupByCategory(files []types.FileEntry, filter string) []types.FileGroup {
	Annotate(files)
	filter = strings.ToLower(strings.TrimSpace(filter))

	buckets := map[string][]types.FileEntry{}
	for _, f := range files {
		if f.IsDir {
			continue
		}
		if filter != "" && f.Category != filter {
			continue
		}
		buckets[f.Category] = append(buckets[f.Category], f)
	}

	keys := make([]string, 0, len(buckets))
	for k := range buckets {
		keys = append(keys, k)
	}
	sort.Strings(keys)

	groups := make([]types.FileGroup, 0, len(keys))
	for _, k := range keys {
		fs := buckets[k]
		sort.Slice(fs, func(i, j int) bool { return fs[i].Name < fs[j].Name })
		groups = append(groups, types.FileGroup{
			Key:   k,
			Label: labelFor(k),
			Count: len(fs),
			Files: fs,
		})
	}
	return groups
}

func labelFor(key string) string {
	labels := map[string]string{
		"image":    "图片",
		"video":    "视频",
		"audio":    "音频",
		"document": "文档",
		"text":     "文本",
		"code":     "代码",
		"archive":  "压缩包",
		"app":      "应用",
		"font":     "字体",
		"other":    "其他",
	}
	if l, ok := labels[key]; ok {
		return l
	}
	return key
}

// SameExt groups files that share the exact extension (更细的同类).
func SameExt(files []types.FileEntry, ext string) []types.FileEntry {
	ext = strings.ToLower(ext)
	if ext != "" && !strings.HasPrefix(ext, ".") {
		ext = "." + ext
	}
	var out []types.FileEntry
	for _, f := range files {
		if f.IsDir {
			continue
		}
		if ext == "" || f.Ext == ext {
			f.Category = CategoryForExt(f.Ext)
			f.Match = "ext"
			out = append(out, f)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out
}

// ExtFromQuery treats query like "png" or ".png" or "image".
func ResolveFilter(query string) (category string, ext string) {
	q := strings.ToLower(strings.TrimSpace(query))
	if q == "" {
		return "", ""
	}
	switch q {
	case "image", "video", "audio", "document", "text", "code", "archive", "app", "font", "other",
		"图片", "视频", "音频", "文档", "文本", "代码", "压缩包", "应用", "字体", "其他":
		zh := map[string]string{
			"图片": "image", "视频": "video", "音频": "audio", "文档": "document",
			"文本": "text", "代码": "code", "压缩包": "archive", "应用": "app",
			"字体": "font", "其他": "other",
		}
		if v, ok := zh[q]; ok {
			return v, ""
		}
		return q, ""
	}
	if strings.HasPrefix(q, ".") {
		return "", q
	}
	if !strings.Contains(q, "/") && filepath.Ext(q) == "" && len(q) <= 8 {
		return "", "." + q
	}
	return "", ""
}
