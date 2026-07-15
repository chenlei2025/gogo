package store

import (
	"bufio"
	"fmt"
	"os"
	"strconv"
	"strings"

	"github.com/chenlei/gogo/scanner/internal/types"
)

// WriteIndexTSV writes a compact index for fast Swift ingest.
// Line format: path \t name \t ext \t is_dir \t size \t mod_time
func WriteIndexTSV(path string, files []types.FileEntry) error {
	f, err := os.Create(path)
	if err != nil {
		return err
	}
	defer f.Close()

	w := bufio.NewWriterSize(f, 1<<20)
	for _, e := range files {
		isDir := 0
		if e.IsDir {
			isDir = 1
		}
		if _, err := fmt.Fprintf(w, "%s\t%s\t%s\t%d\t%d\t%d\n",
			e.Path, e.Name, e.Ext, isDir, e.Size, e.ModTime); err != nil {
			return err
		}
	}
	return w.Flush()
}

// ReadIndexTSV loads entries written by WriteIndexTSV.
func ReadIndexTSV(path string) ([]types.FileEntry, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()

	out := make([]types.FileEntry, 0, 65536)
	sc := bufio.NewScanner(f)
	buf := make([]byte, 0, 64*1024)
	sc.Buffer(buf, 1024*1024)
	for sc.Scan() {
		parts := strings.Split(sc.Text(), "\t")
		if len(parts) < 4 {
			continue
		}
		isDir, _ := strconv.Atoi(parts[3])
		var size, mod int64
		if len(parts) >= 6 {
			size, _ = strconv.ParseInt(parts[4], 10, 64)
			mod, _ = strconv.ParseInt(parts[5], 10, 64)
		}
		out = append(out, types.FileEntry{
			Path:    parts[0],
			Name:    parts[1],
			Ext:     parts[2],
			IsDir:   isDir == 1,
			Size:    size,
			ModTime: mod,
		})
	}
	return out, sc.Err()
}
