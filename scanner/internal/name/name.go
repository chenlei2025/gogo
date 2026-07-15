package name

import (
	"path/filepath"
	"sort"
	"strings"
	"unicode"

	"github.com/chenlei/gogo/scanner/internal/types"
)

// Search matches folder names, file names, and extensions.
// Query examples: "report", ".png", "*.pdf", "pdf"
func Search(entries []types.FileEntry, query string, limit int) []types.FileEntry {
	m := MakeMatcher(query)
	var matched []types.FileEntry
	for _, f := range entries {
		keep, score, kind := m(f)
		if !keep {
			continue
		}
		f.Score = score
		f.Match = kind
		matched = append(matched, f)
	}
	return Rank(matched, limit)
}

// MakeMatcher returns a walk-time filter for query.
// Empty query matches the entire tree (all files and folders).
func MakeMatcher(query string) func(types.FileEntry) (keep bool, score float64, match string) {
	raw := strings.TrimSpace(query)
	q := strings.ToLower(raw)
	if q == "" {
		return MatchAll
	}
	extQ := normalizeExtQuery(q)
	extOnly := isExtOnlyQuery(raw)
	return func(f types.FileEntry) (bool, float64, string) {
		score, kind := scoreEntry(f, q, extQ, extOnly)
		return score > 0, score, kind
	}
}

// MatchAll keeps every file and folder under the scan root.
func MatchAll(f types.FileEntry) (bool, float64, string) {
	if f.IsDir {
		return true, 0, "folder"
	}
	return true, 0, "name"
}

// Rank sorts by file size (largest first) and truncates to limit.
// Directories (size 0) sink to the bottom, then by name.
func Rank(matched []types.FileEntry, limit int) []types.FileEntry {
	if limit <= 0 {
		limit = 200
	}
	sort.Slice(matched, func(i, j int) bool {
		if matched[i].Size != matched[j].Size {
			return matched[i].Size > matched[j].Size
		}
		if matched[i].IsDir != matched[j].IsDir {
			return !matched[i].IsDir // files before empty-size dirs when both 0
		}
		return matched[i].Name < matched[j].Name
	})
	if len(matched) > limit {
		matched = matched[:limit]
	}
	return matched
}

func scoreEntry(f types.FileEntry, q, extQ string, extOnly bool) (float64, string) {
	// Fast path: extension-only queries skip fuzzy name scoring on files.
	if extOnly {
		if f.IsDir {
			bare := strings.TrimPrefix(strings.TrimPrefix(q, "*"), ".")
			if s := scoreName(f.Name, bare); s > 0 {
				return s, "folder"
			}
			return 0, ""
		}
		if extQ != "" && f.Ext == extQ {
			return 96, "ext"
		}
		return 0, ""
	}

	best := 0.0
	kind := ""

	if !f.IsDir && extQ != "" && f.Ext == extQ {
		best = 96
		kind = "ext"
	}

	nameScore := scoreName(f.Name, q)
	if !f.IsDir {
		stem := strings.TrimSuffix(f.Name, filepath.Ext(f.Name))
		if s := scoreName(stem, q); s > nameScore {
			nameScore = s
		}
	}
	if nameScore > best {
		best = nameScore
		if f.IsDir {
			kind = "folder"
		} else {
			kind = "name"
		}
	} else if nameScore > 0 && kind == "" {
		best = nameScore
		if f.IsDir {
			kind = "folder"
		} else {
			kind = "name"
		}
	}

	return best, kind
}

// normalizeExtQuery returns ".png" for "png", ".png", "*.png"; empty if not ext-like.
func normalizeExtQuery(q string) string {
	q = strings.TrimSpace(strings.ToLower(q))
	if q == "" {
		return ""
	}
	if strings.HasPrefix(q, "*.") {
		q = q[1:] // ".png"
	}
	if strings.HasPrefix(q, ".") {
		if isLikelyExt(q[1:]) {
			return q
		}
		return ""
	}
	if isLikelyExt(q) {
		return "." + q
	}
	return ""
}

func isExtOnlyQuery(raw string) bool {
	q := strings.TrimSpace(strings.ToLower(raw))
	// Only ".png" / "*.png" are extension-only; bare "png" still matches names too.
	if strings.HasPrefix(q, "*.") || strings.HasPrefix(q, ".") {
		return normalizeExtQuery(q) != ""
	}
	return false
}

func isLikelyExt(s string) bool {
	if s == "" || len(s) > 8 {
		return false
	}
	for _, r := range s {
		if !(unicode.IsLetter(r) || unicode.IsDigit(r) || r == '+' || r == '-') {
			return false
		}
	}
	// Bare tokens: only treat short known-looking suffixes as extensions.
	if len(s) <= 5 {
		return true
	}
	return false
}

func scoreName(name, query string) float64 {
	n := strings.ToLower(name)
	if n == query {
		return 100
	}
	if strings.HasPrefix(n, query) {
		return 90
	}
	if strings.Contains(n, query) {
		return 70
	}
	if subsequence(n, query) {
		return 50
	}
	tokens := splitTokens(n)
	for _, t := range tokens {
		if strings.HasPrefix(t, query) {
			return 60
		}
		if strings.Contains(t, query) {
			return 45
		}
	}
	return 0
}

func subsequence(s, q string) bool {
	i := 0
	for j := 0; j < len(s) && i < len(q); j++ {
		if s[j] == q[i] {
			i++
		}
	}
	return i == len(q)
}

func splitTokens(s string) []string {
	var tokens []string
	var b strings.Builder
	flush := func() {
		if b.Len() > 0 {
			tokens = append(tokens, b.String())
			b.Reset()
		}
	}
	for _, r := range s {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(unicode.ToLower(r))
		} else {
			flush()
		}
	}
	flush()
	return tokens
}
