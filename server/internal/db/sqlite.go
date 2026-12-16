package db

import (
	"database/sql"
	"fmt"
	"os"
	"path/filepath"

	_ "modernc.org/sqlite"
)

const schemaSQL = `
PRAGMA journal_mode = WAL;
PRAGMA foreign_keys = ON;
PRAGMA busy_timeout = 5000;

CREATE TABLE IF NOT EXISTS items (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	brand TEXT NOT NULL DEFAULT '',
	category TEXT NOT NULL DEFAULT '数码',
	price REAL NOT NULL DEFAULT 0,
	purchase_date TEXT NOT NULL,
	status TEXT NOT NULL DEFAULT 'active',
	room TEXT NOT NULL DEFAULT '未分类',
	container TEXT NOT NULL DEFAULT '',
	warranty_end TEXT NOT NULL DEFAULT '',
	serial_number TEXT NOT NULL DEFAULT '',
	channel TEXT NOT NULL DEFAULT '',
	note TEXT NOT NULL DEFAULT '',
	image_url TEXT NOT NULL DEFAULT '',
	recovered REAL NOT NULL DEFAULT 0,
	retired_date TEXT NOT NULL DEFAULT '',
	retired_reason TEXT NOT NULL DEFAULT '',
	created_at TEXT NOT NULL,
	updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS item_extras (
	id TEXT PRIMARY KEY,
	item_id TEXT NOT NULL,
	name TEXT NOT NULL,
	amount REAL NOT NULL DEFAULT 0,
	date TEXT NOT NULL,
	FOREIGN KEY(item_id) REFERENCES items(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_item_extras_item_id ON item_extras(item_id);
CREATE INDEX IF NOT EXISTS idx_items_status ON items(status);

CREATE TABLE IF NOT EXISTS wishes (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	brand TEXT NOT NULL DEFAULT '',
	category TEXT NOT NULL DEFAULT '数码',
	price REAL NOT NULL DEFAULT 0,
	created_date TEXT NOT NULL,
	cool_days INTEGER NOT NULL DEFAULT 14,
	reason TEXT NOT NULL DEFAULT '',
	image_url TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL DEFAULT 'waiting',
	updated_at TEXT NOT NULL
);
`

func Open(dbPath string) (*sql.DB, error) {
	if dbPath != ":memory:" {
		if err := os.MkdirAll(filepath.Dir(dbPath), 0o755); err != nil {
			return nil, fmt.Errorf("create db dir: %w", err)
		}
	}

	dsn := dbPath
	if dbPath != ":memory:" {
		dsn = dbPath + "?_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=busy_timeout(5000)"
	}

	conn, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("open sqlite: %w", err)
	}
	// SQLite performs best with a single writer connection in WAL mode.
	conn.SetMaxOpenConns(1)

	if _, err := conn.Exec(schemaSQL); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("init schema: %w", err)
	}

	return conn, nil
}
