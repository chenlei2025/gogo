package walk_test

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/chenlei/gogo/scanner/internal/walk"
)

func TestWalkConcurrent(t *testing.T) {
	dir := t.TempDir()
	_ = os.MkdirAll(filepath.Join(dir, "sub", "deep"), 0o755)
	_ = os.WriteFile(filepath.Join(dir, "a.txt"), []byte("a"), 0o644)
	_ = os.WriteFile(filepath.Join(dir, "sub", "b.go"), []byte("b"), 0o644)

	entries, err := walk.Walk(dir, walk.Options{MaxDepth: 5, NeedMeta: false})
	if err != nil {
		t.Fatal(err)
	}
	if len(entries) < 3 {
		t.Fatalf("want >=3 entries, got %d", len(entries))
	}
}

func BenchmarkWalk(b *testing.B) {
	root := os.TempDir()
	b.ResetTimer()
	for i := 0; i < b.N; i++ {
		_, _ = walk.Walk(root, walk.Options{MaxDepth: 3, NeedMeta: false})
	}
}
