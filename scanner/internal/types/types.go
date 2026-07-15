package types

// FileEntry is the shared JSON contract between Go scanner and Swift UI.
// When migrating to Swift, keep these field names identical.
type FileEntry struct {
	Path     string  `json:"path"`
	Name     string  `json:"name"`
	Ext      string  `json:"ext"`
	Size     int64   `json:"size"`
	ModTime  int64   `json:"modTime"` // unix seconds
	IsDir    bool    `json:"isDir"`
	Category string  `json:"category,omitempty"`
	Hash     string  `json:"hash,omitempty"`
	Score    float64 `json:"score,omitempty"`
	Match    string  `json:"match,omitempty"` // name | folder | ext
}

type ScanRequest struct {
	Root     string   `json:"root"`
	Query    string   `json:"query,omitempty"`
	Mode     string   `json:"mode"` // name | category | duplicate
	Category string   `json:"category,omitempty"`
	MaxDepth int      `json:"maxDepth,omitempty"`
	Limit    int      `json:"limit,omitempty"`
	Exclude  []string `json:"exclude,omitempty"`
}

type ScanResult struct {
	Mode    string      `json:"mode"`
	Root    string      `json:"root"`
	Count   int         `json:"count"`
	Elapsed string      `json:"elapsed"`
	Files   []FileEntry `json:"files,omitempty"`
	Groups  []FileGroup `json:"groups,omitempty"`
	Error   string      `json:"error,omitempty"`
}

type FileGroup struct {
	Key   string      `json:"key"`
	Label string      `json:"label"`
	Count int         `json:"count"`
	Files []FileEntry `json:"files"`
}
