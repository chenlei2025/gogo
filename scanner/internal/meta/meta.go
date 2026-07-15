package meta

import (
	"os"
	"runtime"
	"sort"
	"sync"

	"github.com/chenlei/gogo/scanner/internal/types"
)

// FillSizes stats each entry concurrently to populate Size/ModTime.
func FillSizes(entries []types.FileEntry) {
	if len(entries) == 0 {
		return
	}
	workers := runtime.NumCPU()
	if workers > len(entries) {
		workers = len(entries)
	}
	if workers < 1 {
		workers = 1
	}

	ch := make(chan int, workers*2)
	var wg sync.WaitGroup
	for w := 0; w < workers; w++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for i := range ch {
				info, err := os.Lstat(entries[i].Path)
				if err != nil {
					continue
				}
				entries[i].ModTime = info.ModTime().Unix()
				if !entries[i].IsDir {
					entries[i].Size = info.Size()
				}
			}
		}()
	}
	for i := range entries {
		ch <- i
	}
	close(ch)
	wg.Wait()
}

// SortBySizeDesc sorts largest files first.
func SortBySizeDesc(entries []types.FileEntry) {
	sort.Slice(entries, func(i, j int) bool {
		if entries[i].Size != entries[j].Size {
			return entries[i].Size > entries[j].Size
		}
		return entries[i].Name < entries[j].Name
	})
}
