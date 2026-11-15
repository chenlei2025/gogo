package walk

import (
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"

	"github.com/chenlei/gogo/scanner/internal/types"
)

type Options struct {
	MaxDepth int
	Exclude  []string
	// NeedMeta loads Size/ModTime for every entry (duplicate mode).
	NeedMeta bool
	// StatMatches stats only matcher hits (for size ranking).
	StatMatches bool
	// Limit caps per-worker retained matches (0 = unlimited).
	Limit int
	// SkipHidden skips names starting with '.' (default true).
	SkipHidden *bool
	// Workers caps concurrent ReadDir. 0 = auto.
	Workers int
}

// Matcher decides whether to keep an entry during walk. nil keeps all.
type Matcher func(e types.FileEntry) (keep bool, score float64, match string)

func DefaultExclude() []string {
	return []string{
		".git", "node_modules", ".DerivedData", "Pods",
		".Trash", ".trash", ".build", "vendor",
		".npm", ".cargo", ".cache", ".gradle", ".m2",
		"Library", "Caches", "DerivedData", ".derivedData",
		"__pycache__", ".venv", "venv", ".tox",
		".swiftpm", "xcuserdata",
		".Spotlight-V100", ".fseventsd", ".TemporaryItems",
		".DocumentRevisions-V100", ".MobileBackups",
		// Build / package manager artifacts (huge, rarely useful for name search).
		"build", "dist", "target", "coverage",
		".dart_tool", ".next", ".nuxt", ".turbo", ".output",
		".pub-cache", ".idea", "cmake-build-debug", "cmake-build-release",
		"Intermediates.noindex", "Index.noindex", "SDKStatCaches.noindex",
	}
}

// isOpaquePackage reports macOS/iOS bundles that should be indexed as a single
// entry without recursing into thousands of internal files.
func isOpaquePackage(name string) bool {
	for _, suf := range []string{
		".app", ".framework", ".bundle", ".xpc", ".plugin",
		".appex", ".kext", ".qlgenerator", ".saver", ".mdimporter",
	} {
		if strings.HasSuffix(name, suf) {
			return true
		}
	}
	return false
}

func excludeSet(list []string) map[string]struct{} {
	m := make(map[string]struct{}, len(list))
	for _, e := range list {
		m[e] = struct{}{}
	}
	return m
}

func normalize(opt Options) Options {
	if opt.MaxDepth <= 0 {
		opt.MaxDepth = 32
	}
	if len(opt.Exclude) == 0 {
		opt.Exclude = DefaultExclude()
	}
	if opt.Workers <= 0 {
		n := runtime.NumCPU() * 4
		if n < 8 {
			n = 8
		}
		if n > 128 {
			n = 128
		}
		opt.Workers = n
	}
	if opt.SkipHidden == nil {
		t := true
		opt.SkipHidden = &t
	}
	return opt
}

func joinPath(dir, name string) string {
	if dir == "/" {
		return "/" + name
	}
	return dir + string(os.PathSeparator) + name
}

func Walk(root string, opt Options) ([]types.FileEntry, error) {
	return WalkMatch(root, opt, nil)
}

type dirJob struct {
	path  string
	depth int
}

type jobQueue struct {
	mu     sync.Mutex
	cond   *sync.Cond
	jobs   []dirJob
	head   int
	active int
}

func newJobQueue() *jobQueue {
	q := &jobQueue{}
	q.cond = sync.NewCond(&q.mu)
	return q
}

func (q *jobQueue) push(j dirJob) {
	q.mu.Lock()
	q.jobs = append(q.jobs, j)
	q.cond.Signal()
	q.mu.Unlock()
}

func (q *jobQueue) pop() (dirJob, bool) {
	q.mu.Lock()
	defer q.mu.Unlock()
	for q.head >= len(q.jobs) {
		if q.active == 0 {
			return dirJob{}, false
		}
		q.cond.Wait()
	}
	j := q.jobs[q.head]
	q.head++
	// Compact occasionally to avoid unbounded growth.
	if q.head >= 1024 && q.head*2 >= len(q.jobs) {
		q.jobs = append([]dirJob(nil), q.jobs[q.head:]...)
		q.head = 0
	}
	q.active++
	return j, true
}

func (q *jobQueue) done() {
	q.mu.Lock()
	q.active--
	if q.active == 0 && q.head >= len(q.jobs) {
		q.cond.Broadcast()
	}
	q.mu.Unlock()
}

// WalkMatch walks with a worker-pool queue (no per-dir goroutine storm).
func WalkMatch(root string, opt Options, matcher Matcher) ([]types.FileEntry, error) {
	opt = normalize(opt)
	root = filepath.Clean(root)
	ex := excludeSet(opt.Exclude)
	skipDot := *opt.SkipHidden
	limit := opt.Limit

	q := newJobQueue()
	shards := make([][]types.FileEntry, opt.Workers)
	var wg sync.WaitGroup

	process := func(id int, job dirJob, local *[]types.FileEntry) {
		entries, err := os.ReadDir(job.path)
		if err != nil {
			return
		}
		for _, d := range entries {
			name := d.Name()
			if skipDot && len(name) > 0 && name[0] == '.' {
				continue
			}

			if d.IsDir() {
				if _, skip := ex[name]; skip {
					continue
				}
				full := joinPath(job.path, name)
				entry := types.FileEntry{Path: full, Name: name, IsDir: true}
				if opt.NeedMeta {
					if info, e := d.Info(); e == nil {
						entry.ModTime = info.ModTime().Unix()
					}
				}
				if matcher != nil {
					if keep, score, kind := matcher(entry); keep {
						entry.Score = score
						entry.Match = kind
						*local = appendTopN(*local, entry, limit)
					}
				} else {
					*local = append(*local, entry)
				}
				// Index .app/.framework as one item; do not walk internals.
				if isOpaquePackage(name) {
					continue
				}
				if job.depth+1 < opt.MaxDepth {
					q.push(dirJob{path: full, depth: job.depth + 1})
				}
				continue
			}

			if !isWantedFile(d.Type()) {
				continue
			}

			full := joinPath(job.path, name)
			entry := types.FileEntry{
				Path:  full,
				Name:  name,
				Ext:   fastExt(name),
				IsDir: false,
			}

			if matcher != nil {
				keep, score, kind := matcher(entry)
				if !keep {
					continue
				}
				entry.Score = score
				entry.Match = kind
				if opt.StatMatches || opt.NeedMeta {
					if info, e := d.Info(); e == nil {
						entry.Size = info.Size()
						entry.ModTime = info.ModTime().Unix()
					}
				}
				*local = appendTopN(*local, entry, limit)
				continue
			}

			if opt.NeedMeta {
				if info, e := d.Info(); e == nil {
					entry.Size = info.Size()
					entry.ModTime = info.ModTime().Unix()
				}
			}
			*local = append(*local, entry)
		}
	}

	q.push(dirJob{path: root, depth: 0})

	wg.Add(opt.Workers)
	for i := 0; i < opt.Workers; i++ {
		id := i
		go func() {
			defer wg.Done()
			local := make([]types.FileEntry, 0, 128)
			for {
				job, ok := q.pop()
				if !ok {
					shards[id] = local
					return
				}
				process(id, job, &local)
				q.done()
			}
		}()
	}
	wg.Wait()

	total := 0
	for _, s := range shards {
		total += len(s)
	}
	out := make([]types.FileEntry, 0, total)
	for _, s := range shards {
		out = append(out, s...)
	}
	// Concurrent walk yields non-deterministic order; stabilize for reproducible UI.
	if matcher == nil {
		sort.Slice(out, func(i, j int) bool {
			return out[i].Path < out[j].Path
		})
	}
	return out, nil
}

func appendTopN(local []types.FileEntry, e types.FileEntry, limit int) []types.FileEntry {
	if limit <= 0 {
		return append(local, e)
	}
	if len(local) < limit {
		return append(local, e)
	}
	minIdx := 0
	for i := 1; i < len(local); i++ {
		if local[i].Size < local[minIdx].Size {
			minIdx = i
		}
	}
	if e.Size > local[minIdx].Size || (e.Size == local[minIdx].Size && e.Score >= local[minIdx].Score) {
		local[minIdx] = e
	}
	return local
}

func fastExt(name string) string {
	for i := len(name) - 1; i >= 1; i-- {
		c := name[i]
		if c == '.' {
			return strings.ToLower(name[i:])
		}
	}
	return ""
}

func isWantedFile(mode fs.FileMode) bool {
	if mode == 0 {
		return true
	}
	return mode.Type() == 0
}
