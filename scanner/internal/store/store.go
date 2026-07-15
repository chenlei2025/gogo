package store

import (
	"database/sql"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/chenlei/gogo/scanner/internal/types"

	_ "modernc.org/sqlite"
)

// DefaultPath is ~/Library/Application Support/Gogo/cache.db (same as Swift ResultStore).
func DefaultPath() (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(home, "Library", "Application Support", "Gogo", "cache.db"), nil
}

type Store struct {
	db         *sql.DB
	MaxEntries int
	TTL        time.Duration
}

func Open(path string) (*Store, error) {
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", sqliteDSN(path))
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	s := &Store{db: db, MaxEntries: 50, TTL: 7 * 24 * time.Hour}
	if err := s.migrate(); err != nil {
		_ = db.Close()
		return nil, err
	}
	return s, nil
}

// sqliteDSN builds a file: URI with pragmas. Paths under Application Support contain spaces.
func sqliteDSN(path string) string {
	escaped := filepath.ToSlash(path)
	escaped = strings.ReplaceAll(escaped, " ", "%20")
	escaped = strings.ReplaceAll(escaped, "#", "%23")
	escaped = strings.ReplaceAll(escaped, "?", "%3F")
	return "file:" + escaped + "?_pragma=busy_timeout(10000)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)"
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) migrate() error {
	_, err := s.db.Exec(`
CREATE TABLE IF NOT EXISTS scans (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    mode TEXT NOT NULL,
    root TEXT NOT NULL,
    query TEXT NOT NULL DEFAULT '',
    engine TEXT NOT NULL DEFAULT 'go',
    count INTEGER NOT NULL DEFAULT 0,
    elapsed TEXT,
    payload TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_scans_lookup ON scans(mode, root, query, created_at);
CREATE INDEX IF NOT EXISTS idx_scans_created ON scans(created_at DESC);
`)
	if err != nil {
		return err
	}
	// Keep only the newest row per keyword (case-insensitive).
	if _, err := s.db.Exec(`
DELETE FROM scans WHERE id NOT IN (
  SELECT MAX(id) FROM scans GROUP BY LOWER(TRIM(query))
)`); err != nil {
		return err
	}
	return s.migrateIndex()
}

func (s *Store) Save(result types.ScanResult, query, engine string) (int64, error) {
	payload, err := json.Marshal(result)
	if err != nil {
		return 0, err
	}
	now := time.Now().Unix()
	q := strings.ToLower(strings.TrimSpace(query))

	tx, err := s.db.Begin()
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.Exec(`DELETE FROM scans WHERE LOWER(TRIM(query)) = ?`, q); err != nil {
		return 0, err
	}
	res, err := tx.Exec(`
INSERT INTO scans(mode, root, query, engine, count, elapsed, payload, created_at)
VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
		result.Mode, result.Root, q, engine, result.Count, result.Elapsed, string(payload), now)
	if err != nil {
		return 0, err
	}
	id, err := res.LastInsertId()
	if err != nil {
		return 0, err
	}
	if err := tx.Commit(); err != nil {
		return 0, err
	}
	if err := s.purge(); err != nil {
		return id, err
	}
	return id, nil
}

type Cached struct {
	ID        int64
	Mode      string
	Root      string
	Query     string
	Engine    string
	Count     int
	Elapsed   string
	CreatedAt int64
	Result    types.ScanResult
}

func (s *Store) Cached(mode, root, query string) (*Cached, error) {
	minCreated := int64(0)
	if s.TTL > 0 {
		minCreated = time.Now().Add(-s.TTL).Unix()
	}
	row := s.db.QueryRow(`
SELECT id, mode, root, query, engine, count, elapsed, payload, created_at
FROM scans
WHERE mode = ? AND root = ? AND query = ? AND created_at >= ?
ORDER BY created_at DESC
LIMIT 1`, mode, root, query, minCreated)

	var c Cached
	var payload string
	if err := row.Scan(&c.ID, &c.Mode, &c.Root, &c.Query, &c.Engine, &c.Count, &c.Elapsed, &payload, &c.CreatedAt); err != nil {
		if err == sql.ErrNoRows {
			return nil, nil
		}
		return nil, err
	}
	if err := json.Unmarshal([]byte(payload), &c.Result); err != nil {
		return nil, err
	}
	return &c, nil
}

func (s *Store) purge() error {
	if s.TTL > 0 {
		cutoff := time.Now().Add(-s.TTL).Unix()
		if _, err := s.db.Exec(`DELETE FROM scans WHERE created_at < ?`, cutoff); err != nil {
			return err
		}
	}
	limit := s.MaxEntries
	if limit <= 0 {
		limit = 50
	}
	_, err := s.db.Exec(`
DELETE FROM scans WHERE id NOT IN (
  SELECT id FROM scans ORDER BY created_at DESC LIMIT ?
)`, limit)
	return err
}
