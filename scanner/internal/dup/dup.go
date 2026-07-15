package dup

import (
	"fmt"
	"hash/maphash"
	"io"
	"os"
	"runtime"
	"sort"
	"sync"

	"github.com/chenlei/gogo/scanner/internal/types"
)

const sampleSize = 8 * 1024

// FindDuplicates groups files with identical size + content fingerprint.
func FindDuplicates(files []types.FileEntry, limitGroups int) []types.FileGroup {
	if limitGroups <= 0 {
		limitGroups = 100
	}

	bySize := map[int64][]types.FileEntry{}
	for _, f := range files {
		if f.IsDir || f.Size == 0 {
			continue
		}
		bySize[f.Size] = append(bySize[f.Size], f)
	}

	var jobs []types.FileEntry
	for _, group := range bySize {
		if len(group) < 2 {
			continue
		}
		jobs = append(jobs, group...)
	}
	if len(jobs) == 0 {
		return nil
	}

	workers := runtime.NumCPU()
	if workers < 2 {
		workers = 2
	}
	if workers > 16 {
		workers = 16
	}

	seed := maphash.MakeSeed() // shared so hashes are comparable
	type hashed struct {
		f types.FileEntry
		h string
	}
	results := make([]hashed, len(jobs))
	ch := make(chan int, workers*4)
	var wg sync.WaitGroup

	for w := 0; w < workers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			buf := make([]byte, sampleSize)
			for i := range ch {
				f := jobs[i]
				h, err := fileFingerprint(f.Path, f.Size, buf, seed)
				if err != nil {
					continue
				}
				f.Hash = h
				results[i] = hashed{f: f, h: h}
			}
		}()
	}
	for i := range jobs {
		ch <- i
	}
	close(ch)
	wg.Wait()

	hashBuckets := map[string][]types.FileEntry{}
	for _, r := range results {
		if r.h == "" {
			continue
		}
		hashBuckets[r.h] = append(hashBuckets[r.h], r.f)
	}

	var groups []types.FileGroup
	for h, fs := range hashBuckets {
		if len(fs) < 2 {
			continue
		}
		sort.Slice(fs, func(i, j int) bool { return fs[i].Path < fs[j].Path })
		key := h
		if len(key) > 12 {
			key = key[:12]
		}
		groups = append(groups, types.FileGroup{
			Key:   key,
			Label: "重复 · " + formatSize(fs[0].Size),
			Count: len(fs),
			Files: fs,
		})
	}

	sort.Slice(groups, func(i, j int) bool {
		if groups[i].Count != groups[j].Count {
			return groups[i].Count > groups[j].Count
		}
		return groups[i].Files[0].Size > groups[j].Files[0].Size
	})
	if len(groups) > limitGroups {
		groups = groups[:limitGroups]
	}
	return groups
}

func fileFingerprint(path string, size int64, buf []byte, seed maphash.Seed) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()

	var h maphash.Hash
	h.SetSeed(seed)

	n, err := io.ReadFull(f, buf)
	if err != nil && err != io.ErrUnexpectedEOF && err != io.EOF {
		return "", err
	}
	_, _ = h.Write(buf[:n])
	var sz [8]byte
	for i := 0; i < 8; i++ {
		sz[i] = byte(size >> (56 - 8*i))
	}
	_, _ = h.Write(sz[:])
	return fmt.Sprintf("%016x", h.Sum64()), nil
}

func formatSize(n int64) string {
	const (
		kb = 1024
		mb = kb * 1024
		gb = mb * 1024
	)
	switch {
	case n >= gb:
		return fmt.Sprintf("%.1f GB", float64(n)/float64(gb))
	case n >= mb:
		return fmt.Sprintf("%.1f MB", float64(n)/float64(mb))
	case n >= kb:
		return fmt.Sprintf("%.1f KB", float64(n)/float64(kb))
	default:
		return fmt.Sprintf("%d B", n)
	}
}
