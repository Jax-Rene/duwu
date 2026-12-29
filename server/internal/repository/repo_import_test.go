package repository

import (
	"context"
	"database/sql"
	"testing"

	"github.com/duwu/server/internal/model"
	_ "modernc.org/sqlite"
)

func openTestStore(t *testing.T) (*Store, *sql.DB) {
	t.Helper()
	conn, err := sql.Open("sqlite", ":memory:")
	if err != nil {
		t.Fatalf("open sqlite: %v", err)
	}
	conn.SetMaxOpenConns(1)
	t.Cleanup(func() { _ = conn.Close() })

	const schema = `
	CREATE TABLE items (
		id TEXT PRIMARY KEY,
		name TEXT NOT NULL DEFAULT '',
		brand TEXT NOT NULL DEFAULT '',
		category TEXT NOT NULL DEFAULT '',
		price REAL NOT NULL DEFAULT 0,
		purchase_date TEXT NOT NULL DEFAULT '',
		status TEXT NOT NULL DEFAULT 'active',
		room TEXT NOT NULL DEFAULT '',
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
		created_at TEXT NOT NULL DEFAULT '',
		updated_at TEXT NOT NULL DEFAULT ''
	);
	CREATE TABLE item_extras (
		id TEXT PRIMARY KEY,
		item_id TEXT NOT NULL,
		name TEXT NOT NULL DEFAULT '',
		amount REAL NOT NULL DEFAULT 0,
		date TEXT NOT NULL DEFAULT ''
	);
	CREATE TABLE wishes (
		id TEXT PRIMARY KEY,
		name TEXT NOT NULL DEFAULT '',
		brand TEXT NOT NULL DEFAULT '',
		category TEXT NOT NULL DEFAULT '',
		price REAL NOT NULL DEFAULT 0,
		target_price REAL NOT NULL DEFAULT 0,
		source_url TEXT NOT NULL DEFAULT '',
		monitor_enabled INTEGER NOT NULL DEFAULT 0,
		monitor_interval_hours INTEGER NOT NULL DEFAULT 24,
		last_checked_at TEXT NOT NULL DEFAULT '',
		last_check_status TEXT NOT NULL DEFAULT '',
		last_check_message TEXT NOT NULL DEFAULT '',
		created_date TEXT NOT NULL DEFAULT '',
		cool_days INTEGER NOT NULL DEFAULT 14,
		reason TEXT NOT NULL DEFAULT '',
		image_url TEXT NOT NULL DEFAULT '',
		status TEXT NOT NULL DEFAULT 'waiting',
		updated_at TEXT NOT NULL DEFAULT ''
	);
	CREATE TABLE wish_price_records (
		id TEXT PRIMARY KEY,
		wish_id TEXT NOT NULL,
		price REAL NOT NULL DEFAULT 0,
		source TEXT NOT NULL DEFAULT 'manual',
		note TEXT NOT NULL DEFAULT '',
		recorded_at TEXT NOT NULL DEFAULT ''
	);`
	if _, err := conn.Exec(schema); err != nil {
		t.Fatalf("init schema: %v", err)
	}
	return New(conn), conn
}

func TestImportSnapshotAtomicRollbackOnFailure(t *testing.T) {
	ctx := context.Background()
	store, conn := openTestStore(t)

	_, err := store.UpsertItem(ctx, model.AssetItem{
		ID:    "it_existing",
		Name:  "旧相机",
		Price: 5000,
		Extras: []model.ItemExtra{
			{ID: "ex_old", Name: "原装电池", Amount: 300, Date: "2025-01-01"},
		},
	})
	if err != nil {
		t.Fatalf("seed item: %v", err)
	}
	if _, err := store.UpsertWish(ctx, model.WishItem{ID: "ws_existing", Name: "旧心愿", Price: 100}); err != nil {
		t.Fatalf("seed wish: %v", err)
	}

	// Inject a mid-import failure on a specific wish ID to verify transactional rollback.
	if _, err := conn.Exec(`
		CREATE TRIGGER fail_wish_import
		BEFORE INSERT ON wishes
		WHEN NEW.id = 'ws_fail'
		BEGIN
			SELECT RAISE(ABORT, 'injected import failure');
		END;
	`); err != nil {
		t.Fatalf("create trigger: %v", err)
	}

	snap := model.Snapshot{
		Items: []model.AssetItem{
			{
				ID:    "it_existing",
				Name:  "被覆盖相机",
				Price: 9999,
				Extras: []model.ItemExtra{
					{ID: "ex_replaced", Name: "新配件", Amount: 999, Date: "2026-01-01"},
				},
			},
			{
				ID:    "it_new",
				Name:  "新笔记本",
				Price: 12000,
				Extras: []model.ItemExtra{
					{ID: "ex_new", Name: "延保", Amount: 1200, Date: "2026-01-02"},
				},
			},
		},
		Wishes: []model.WishItem{
			{ID: "ws_ok", Name: "新心愿", Price: 200},
			{ID: "ws_fail", Name: "触发失败", Price: 300},
		},
	}

	if err := store.ImportSnapshot(ctx, snap); err == nil {
		t.Fatalf("expected ImportSnapshot error from injected trigger")
	}

	got, err := store.Snapshot(ctx)
	if err != nil {
		t.Fatalf("read snapshot after rollback: %v", err)
	}
	if len(got.Items) != 1 || got.Items[0].ID != "it_existing" || got.Items[0].Name != "旧相机" {
		t.Fatalf("existing item was modified or partial item persisted: %+v", got.Items)
	}
	if len(got.Items[0].Extras) != 1 || got.Items[0].Extras[0].ID != "ex_old" {
		t.Fatalf("existing extras were not rolled back: %+v", got.Items[0].Extras)
	}
	if len(got.Wishes) != 1 || got.Wishes[0].ID != "ws_existing" {
		t.Fatalf("wishes were not rolled back: %+v", got.Wishes)
	}
}

func TestImportSnapshotMergeSemantics(t *testing.T) {
	ctx := context.Background()
	store, _ := openTestStore(t)

	if _, err := store.UpsertItem(ctx, model.AssetItem{ID: "it_keep", Name: "保留物品", Price: 100}); err != nil {
		t.Fatalf("seed keep item: %v", err)
	}
	if _, err := store.UpsertItem(ctx, model.AssetItem{ID: "it_update", Name: "更新前", Price: 200}); err != nil {
		t.Fatalf("seed update item: %v", err)
	}

	err := store.ImportSnapshot(ctx, model.Snapshot{
		Items: []model.AssetItem{
			{ID: "it_update", Name: "更新后", Price: 250},
			{ID: "it_added", Name: "新增物品", Price: 300},
		},
		Wishes: []model.WishItem{
			{ID: "ws_wait", Name: "待购心愿", Price: 400, Status: model.WishWaiting},
		},
		ArchivedWishes: []model.WishItem{
			{ID: "ws_arch", Name: "已放弃心愿", Price: 500, Status: model.WishAbandoned},
		},
	})
	if err != nil {
		t.Fatalf("ImportSnapshot failed: %v", err)
	}

	got, err := store.Snapshot(ctx)
	if err != nil {
		t.Fatalf("read snapshot: %v", err)
	}
	if len(got.Items) != 3 {
		t.Fatalf("expected 3 merged items, got %d: %+v", len(got.Items), got.Items)
	}
	byID := make(map[string]model.AssetItem, len(got.Items))
	for _, it := range got.Items {
		byID[it.ID] = it
	}
	if byID["it_keep"].Name != "保留物品" || byID["it_update"].Name != "更新后" || byID["it_added"].Name != "新增物品" {
		t.Fatalf("unexpected merged items: %+v", byID)
	}
	if len(got.Wishes) != 1 || got.Wishes[0].ID != "ws_wait" {
		t.Fatalf("unexpected waiting wishes: %+v", got.Wishes)
	}
	if len(got.ArchivedWishes) != 1 || got.ArchivedWishes[0].ID != "ws_arch" {
		t.Fatalf("unexpected archived wishes: %+v", got.ArchivedWishes)
	}
}
