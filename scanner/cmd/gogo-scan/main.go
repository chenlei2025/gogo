package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"github.com/chenlei/gogo/scanner/internal/classify"
	"github.com/chenlei/gogo/scanner/internal/dup"
	"github.com/chenlei/gogo/scanner/internal/meta"
	"github.com/chenlei/gogo/scanner/internal/name"
	"github.com/chenlei/gogo/scanner/internal/store"
	"github.com/chenlei/gogo/scanner/internal/types"
	"github.com/chenlei/gogo/scanner/internal/walk"
)

func main() {
	mode := flag.String("mode", "name", "scan mode: name | category | duplicate | index")
	root := flag.String("root", "", "directory to scan (required)")
	query := flag.String("query", "", "folder/file name, extension (.png/pdf), or category")
	maxDepth := flag.Int("max-depth", 20, "max directory depth")
	limit := flag.Int("limit", 1000, "max results")
	dbPath := flag.String("db", "", "sqlite path (default: ~/Library/Application Support/Gogo/cache.db)")
	outPath := flag.String("out", "", "for index mode: write compact TSV index to this path (fast path)")
	noDB := flag.Bool("no-db", false, "do not write results to sqlite")
	useCache := flag.Bool("use-cache", false, "return cached sqlite result if present")
	clearDB := flag.Bool("clear-db", false, "clear sqlite cache database and exit")
	flag.Parse()

	resolveDB := func() (string, error) {
		if *dbPath != "" {
			return *dbPath, nil
		}
		return store.DefaultPath()
	}

	if *clearDB {
		path, err := resolveDB()
		if err != nil {
			fmt.Fprintf(os.Stderr, "db path: %v\n", err)
			os.Exit(1)
		}
		st, err := store.Open(path)
		if err != nil {
			fmt.Fprintf(os.Stderr, "open db: %v\n", err)
			os.Exit(1)
		}
		defer st.Close()
		if err := st.ClearAll(); err != nil {
			fmt.Fprintf(os.Stderr, "clear db: %v\n", err)
			os.Exit(1)
		}
		fmt.Printf("cleared %s\n", path)
		return
	}

	// Everything-style: build full file index once.
	if *mode == "index" {
		result := buildIndex(*root, *maxDepth, *outPath, *dbPath, *noDB)
		enc := json.NewEncoder(os.Stdout)
		enc.SetEscapeHTML(false)
		_ = enc.Encode(result)
		if result.Error != "" {
			os.Exit(1)
		}
		return
	}

	var st *store.Store
	if !*noDB {
		path, err := resolveDB()
		if err != nil {
			fmt.Fprintf(os.Stderr, "db path: %v\n", err)
			os.Exit(1)
		}
		st, err = store.Open(path)
		if err != nil {
			fmt.Fprintf(os.Stderr, "open db: %v\n", err)
			os.Exit(1)
		}
		defer st.Close()

		if *useCache {
			if hit, err := st.Cached(*mode, *root, *query); err == nil && hit != nil {
				enc := json.NewEncoder(os.Stdout)
				enc.SetEscapeHTML(false)
				_ = enc.Encode(hit.Result)
				return
			}
		}
	}

	result := run(*mode, *root, *query, *maxDepth, *limit)
	if st != nil && result.Error == "" {
		if _, err := st.Save(result, *query, "go"); err != nil {
			fmt.Fprintf(os.Stderr, "save cache: %v\n", err)
		}
	}

	enc := json.NewEncoder(os.Stdout)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(result); err != nil {
		fmt.Fprintf(os.Stderr, "encode: %v\n", err)
		os.Exit(1)
	}
	if result.Error != "" {
		os.Exit(1)
	}
}

func buildIndex(root string, maxDepth int, outPath, dbPath string, noDB bool) types.ScanResult {
	start := time.Now()
	out := types.ScanResult{Mode: "index", Root: root}
	if root == "" {
		out.Error = "root is required"
		return out
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		out.Error = "root must be an existing directory"
		return out
	}

	files, err := walk.Walk(root, walk.Options{
		MaxDepth: maxDepth,
		NeedMeta: true, // size + mtime for UI columns
	})
	if err != nil {
		out.Error = err.Error()
		return out
	}

	// App fast path: TSV only (Swift loads memory, persists SQLite later).
	if outPath != "" {
		if err := store.WriteIndexTSV(outPath, files); err != nil {
			out.Error = err.Error()
			return out
		}
		out.Count = len(files)
		out.Elapsed = time.Since(start).Round(time.Millisecond).String()
		return out
	}

	if !noDB {
		path := dbPath
		if path == "" {
			path, err = store.DefaultPath()
			if err != nil {
				out.Error = err.Error()
				return out
			}
		}
		st, err := store.Open(path)
		if err != nil {
			out.Error = err.Error()
			return out
		}
		elapsed := time.Since(start).Round(time.Millisecond).String()
		if err := st.ReplaceIndex(root, files, elapsed); err != nil {
			_ = st.Close()
			out.Error = err.Error()
			return out
		}
		_ = st.Close()
	}

	out.Count = len(files)
	out.Elapsed = time.Since(start).Round(time.Millisecond).String()
	return out
}

func run(mode, root, query string, maxDepth, limit int) types.ScanResult {
	start := time.Now()
	out := types.ScanResult{Mode: mode, Root: root}

	if root == "" {
		out.Error = "root is required"
		return out
	}
	info, err := os.Stat(root)
	if err != nil || !info.IsDir() {
		out.Error = "root must be an existing directory"
		return out
	}

	switch mode {
	case "name":
		matcher := name.MakeMatcher(query)
		matched, err := walk.WalkMatch(root, walk.Options{
			MaxDepth:    maxDepth,
			StatMatches: true,
			Limit:       limit,
		}, matcher)
		if err != nil {
			out.Error = err.Error()
			return out
		}
		matched = name.Rank(matched, limit)
		out.Files = matched
		out.Count = len(matched)

	case "category":
		cat, ext := classify.ResolveFilter(query)
		if ext != "" {
			extMatcher := func(e types.FileEntry) (bool, float64, string) {
				if e.IsDir {
					return false, 0, ""
				}
				if e.Ext == ext {
					return true, 96, "ext"
				}
				return false, 0, ""
			}
			matched, err := walk.WalkMatch(root, walk.Options{
				MaxDepth:    maxDepth,
				StatMatches: true,
				Limit:       limit,
			}, extMatcher)
			if err != nil {
				out.Error = err.Error()
				return out
			}
			meta.SortBySizeDesc(matched)
			if limit > 0 && len(matched) > limit {
				matched = matched[:limit]
			}
			out.Files = matched
			out.Count = len(matched)
		} else {
			files, err := walk.Walk(root, walk.Options{MaxDepth: maxDepth})
			if err != nil {
				out.Error = err.Error()
				return out
			}
			groups := classify.GroupByCategory(files, cat)
			total := 0
			for i := range groups {
				meta.FillSizes(groups[i].Files)
				meta.SortBySizeDesc(groups[i].Files)
				if limit > 0 && len(groups[i].Files) > limit {
					groups[i].Files = groups[i].Files[:limit]
				}
				total += groups[i].Count
			}
			out.Groups = groups
			out.Count = total
		}

	case "duplicate":
		files, err := walk.Walk(root, walk.Options{MaxDepth: maxDepth, NeedMeta: true})
		if err != nil {
			out.Error = err.Error()
			return out
		}
		groups := dup.FindDuplicates(files, limit)
		total := 0
		for _, g := range groups {
			total += g.Count
		}
		out.Groups = groups
		out.Count = total

	default:
		out.Error = "unknown mode: " + mode
	}

	out.Elapsed = time.Since(start).Round(time.Millisecond).String()
	return out
}
