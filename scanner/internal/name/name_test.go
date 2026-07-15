package name_test

import (
	"testing"

	"github.com/chenlei/gogo/scanner/internal/name"
	"github.com/chenlei/gogo/scanner/internal/types"
)

func TestSearchNameFolderExt(t *testing.T) {
	entries := []types.FileEntry{
		{Name: "Reports", Path: "/a/Reports", IsDir: true},
		{Name: "Report2024.pdf", Path: "/a/Report2024.pdf", Ext: ".pdf"},
		{Name: "photo.jpg", Path: "/a/photo.jpg", Ext: ".jpg"},
		{Name: "notes.pdf", Path: "/a/notes.pdf", Ext: ".pdf"},
	}

	byName := name.Search(entries, "report", 10)
	if len(byName) < 2 {
		t.Fatalf("name search want >=2, got %d", len(byName))
	}
	foundFolder := false
	for _, e := range byName {
		if e.IsDir && e.Match == "folder" {
			foundFolder = true
		}
	}
	if !foundFolder {
		t.Fatal("expected folder match for Reports")
	}

	byExt := name.Search(entries, ".pdf", 10)
	if len(byExt) != 2 {
		t.Fatalf("ext search want 2 pdf, got %d", len(byExt))
	}
	for _, e := range byExt {
		if e.Match != "ext" {
			t.Fatalf("want match=ext, got %q for %s", e.Match, e.Name)
		}
	}

	byBare := name.Search(entries, "jpg", 10)
	if len(byBare) != 1 || byBare[0].Ext != ".jpg" {
		t.Fatalf("bare ext jpg failed: %+v", byBare)
	}
}
