package store

import (
	"fmt"
	"strings"

	"github.com/chenlei/gogo/scanner/internal/types"
)

func (s *Store) migrateIndex() error {
	_, err := s.db.Exec(`
CREATE TABLE IF NOT EXISTS file_index (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    root TEXT NOT NULL,
    path TEXT NOT NULL,
    name TEXT NOT NULL,
    name_lower TEXT NOT NULL,
    ext TEXT NOT NULL DEFAULT '',
    size INTEGER NOT NULL DEFAULT 0,
    mod_time INTEGER NOT NULL DEFAULT 0,
    is_dir INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS idx_file_root ON file_index(root);
CREATE INDEX IF NOT EXISTS idx_file_name ON file_index(root, name_lower);
CREATE INDEX IF NOT EXISTS idx_file_ext ON file_index(root, ext);
CREATE TABLE IF NOT EXISTS index_meta (
    root TEXT PRIMARY KEY,
    count INTEGER NOT NULL DEFAULT 0,
    built_at INTEGER NOT NULL DEFAULT 0,
    elapsed TEXT
);
`)
	return err
}

// ReplaceIndex replaces all indexed files for a root.
// Inserts in chunks to keep WAL growth and lock duration bounded.
func (s *Store) ReplaceIndex(root string, files []types.FileEntry, elapsed string) error {
	if _, err := s.db.Exec(`DELETE FROM file_index WHERE root = ?`, root); err != nil {
		return err
	}

	const chunk = 2000
	for i := 0; i < len(files); i += chunk {
		end := i + chunk
		if end > len(files) {
			end = len(files)
		}
		if err := s.insertIndexChunk(root, files[i:end]); err != nil {
			return err
		}
	}

	_, err := s.db.Exec(`
INSERT INTO index_meta(root, count, built_at, elapsed) VALUES (?, ?, strftime('%s','now'), ?)
ON CONFLICT(root) DO UPDATE SET
  count=excluded.count, built_at=excluded.built_at, elapsed=excluded.elapsed
`, root, len(files), elapsed)
	return err
}

func (s *Store) insertIndexChunk(root string, files []types.FileEntry) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback() }()

	stmt, err := tx.Prepare(`
INSERT INTO file_index(root, path, name, name_lower, ext, size, mod_time, is_dir)
VALUES (?, ?, ?, ?, ?, ?, ?, ?)`)
	if err != nil {
		return err
	}
	defer stmt.Close()

	for _, f := range files {
		isDir := 0
		if f.IsDir {
			isDir = 1
		}
		if _, err := stmt.Exec(
			root, f.Path, f.Name, strings.ToLower(f.Name), f.Ext,
			f.Size, f.ModTime, isDir,
		); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// LoadIndex returns all indexed entries for root.
func (s *Store) LoadIndex(root string) ([]types.FileEntry, error) {
	rows, err := s.db.Query(`
SELECT path, name, ext, size, mod_time, is_dir
FROM file_index WHERE root = ?`, root)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := make([]types.FileEntry, 0, 4096)
	for rows.Next() {
		var e types.FileEntry
		var isDir int
		if err := rows.Scan(&e.Path, &e.Name, &e.Ext, &e.Size, &e.ModTime, &isDir); err != nil {
			return nil, err
		}
		e.IsDir = isDir == 1
		out = append(out, e)
	}
	return out, rows.Err()
}

// IndexCount returns how many files are indexed for root (0 if none).
func (s *Store) IndexCount(root string) (int, error) {
	var n int
	err := s.db.QueryRow(`SELECT count FROM index_meta WHERE root = ?`, root).Scan(&n)
	if err != nil {
		return 0, nil // no index
	}
	return n, nil
}

// ClearIndex removes file index data (keeps scan history unless ClearAll).
func (s *Store) ClearIndex() error {
	if _, err := s.db.Exec(`DELETE FROM file_index`); err != nil {
		return err
	}
	_, err := s.db.Exec(`DELETE FROM index_meta`)
	return err
}

func (s *Store) ClearAll() error {
	if _, err := s.db.Exec(`DELETE FROM scans`); err != nil {
		return err
	}
	if err := s.ClearIndex(); err != nil {
		return err
	}
	_, err := s.db.Exec(`PRAGMA wal_checkpoint(TRUNCATE)`)
	return err
}

func (s *Store) PathInfo() string {
	return fmt.Sprintf("max=%d ttl=%s", s.MaxEntries, s.TTL)
}
