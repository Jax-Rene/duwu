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
	receipt_urls TEXT NOT NULL DEFAULT '[]',
	maintenance_days INTEGER NOT NULL DEFAULT 0,
	last_maintained_date TEXT NOT NULL DEFAULT '',
	recovered REAL NOT NULL DEFAULT 0,
	retired_date TEXT NOT NULL DEFAULT '',
	retired_reason TEXT NOT NULL DEFAULT '',
	hidden INTEGER NOT NULL DEFAULT 0,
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
	target_price REAL NOT NULL DEFAULT 0,
	source_url TEXT NOT NULL DEFAULT '',
	monitor_enabled INTEGER NOT NULL DEFAULT 0,
	monitor_interval_hours INTEGER NOT NULL DEFAULT 24,
	last_checked_at TEXT NOT NULL DEFAULT '',
	last_check_status TEXT NOT NULL DEFAULT '',
	last_check_message TEXT NOT NULL DEFAULT '',
	created_date TEXT NOT NULL,
	cool_days INTEGER NOT NULL DEFAULT 14,
	reason TEXT NOT NULL DEFAULT '',
	image_url TEXT NOT NULL DEFAULT '',
	status TEXT NOT NULL DEFAULT 'waiting',
	updated_at TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS wish_price_records (
	id TEXT PRIMARY KEY,
	wish_id TEXT NOT NULL,
	price REAL NOT NULL DEFAULT 0,
	source TEXT NOT NULL DEFAULT 'manual',
	note TEXT NOT NULL DEFAULT '',
	recorded_at TEXT NOT NULL,
	FOREIGN KEY(wish_id) REFERENCES wishes(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_wish_price_records_wish_id ON wish_price_records(wish_id);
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

	if err := migrateSchema(conn); err != nil {
		_ = conn.Close()
		return nil, fmt.Errorf("migrate schema: %w", err)
	}

	return conn, nil
}

func migrateSchema(conn *sql.DB) error {
	migrations := []struct {
		table  string
		column string
		ddl    string
	}{
		{"items", "receipt_urls", `ALTER TABLE items ADD COLUMN receipt_urls TEXT NOT NULL DEFAULT '[]'`},
		{"items", "maintenance_days", `ALTER TABLE items ADD COLUMN maintenance_days INTEGER NOT NULL DEFAULT 0`},
		{"items", "last_maintained_date", `ALTER TABLE items ADD COLUMN last_maintained_date TEXT NOT NULL DEFAULT ''`},
		{"items", "hidden", `ALTER TABLE items ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0`},
		{"wishes", "target_price", `ALTER TABLE wishes ADD COLUMN target_price REAL NOT NULL DEFAULT 0`},
		{"wishes", "source_url", `ALTER TABLE wishes ADD COLUMN source_url TEXT NOT NULL DEFAULT ''`},
		{"wishes", "monitor_enabled", `ALTER TABLE wishes ADD COLUMN monitor_enabled INTEGER NOT NULL DEFAULT 0`},
		{"wishes", "monitor_interval_hours", `ALTER TABLE wishes ADD COLUMN monitor_interval_hours INTEGER NOT NULL DEFAULT 24`},
		{"wishes", "last_checked_at", `ALTER TABLE wishes ADD COLUMN last_checked_at TEXT NOT NULL DEFAULT ''`},
		{"wishes", "last_check_status", `ALTER TABLE wishes ADD COLUMN last_check_status TEXT NOT NULL DEFAULT ''`},
		{"wishes", "last_check_message", `ALTER TABLE wishes ADD COLUMN last_check_message TEXT NOT NULL DEFAULT ''`},
	}

	for _, m := range migrations {
		exists, err := columnExists(conn, m.table, m.column)
		if err != nil {
			return err
		}
		if !exists {
			if _, err := conn.Exec(m.ddl); err != nil {
				return fmt.Errorf("add column %s.%s: %w", m.table, m.column, err)
			}
		}
	}
	return nil
}

func columnExists(conn *sql.DB, table, column string) (bool, error) {
	rows, err := conn.Query(fmt.Sprintf("PRAGMA table_info(%s)", table))
	if err != nil {
		return false, err
	}
	defer rows.Close()

	for rows.Next() {
		var (
			cid        int
			name       string
			colType    string
			notNull    int
			defaultVal sql.NullString
			pk         int
		)
		if err := rows.Scan(&cid, &name, &colType, &notNull, &defaultVal, &pk); err != nil {
			return false, err
		}
		if name == column {
			return true, nil
		}
	}
	return false, rows.Err()
}
