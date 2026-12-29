package repository

import (
	"context"
	"errors"
	"path/filepath"
	"testing"

	"github.com/duwu/server/internal/db"
	"github.com/duwu/server/internal/model"
)

func TestWishPriceHistoryLifecycleAndMigration(t *testing.T) {
	ctx := context.Background()
	dbPath := filepath.Join(t.TempDir(), "legacy.db")

	// Seed a legacy DB without the new price monitoring columns or records table.
	conn, err := db.Open(dbPath)
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	store := New(conn)
	defer conn.Close()

	wish, err := store.UpsertWish(ctx, model.WishItem{
		ID:                   "ws_1",
		Name:                 "Ricoh GR IIIx",
		Brand:                "Ricoh",
		Category:             "摄影",
		Price:                7499,
		TargetPrice:          7000,
		SourceURL:            "https://example.com/item/1",
		MonitorEnabled:       true,
		MonitorIntervalHours: 24,
		CreatedDate:          "2026-12-01",
		CoolDays:             14,
		PriceHistory: []model.WishPricePoint{
			{ID: "wp_init", WishID: "ws_1", Price: 7499, Source: "initial", Note: "首次记录", RecordedAt: "2026-12-01T00:00:00Z"},
		},
	})
	if err != nil {
		t.Fatalf("upsert wish: %v", err)
	}
	if len(wish.PriceHistory) != 1 || wish.TargetPrice != 7000 || !wish.MonitorEnabled {
		t.Fatalf("unexpected wish after upsert: %+v", wish)
	}

	updated, err := store.AddWishPriceRecord(ctx, "ws_1", model.WishPricePoint{
		ID:         "wp_2",
		Price:      6899,
		Source:     "direct",
		Note:       "券后价",
		RecordedAt: "2026-12-10T09:00:00Z",
	}, "ok", "已直抓到新低")
	if err != nil {
		t.Fatalf("add price record: %v", err)
	}
	if updated.Price != 6899 || len(updated.PriceHistory) != 2 || updated.LastCheckStatus != "ok" {
		t.Fatalf("unexpected wish after add record: %+v", updated)
	}

	snap, err := store.Snapshot(ctx)
	if err != nil {
		t.Fatalf("snapshot: %v", err)
	}
	if len(snap.Wishes) != 1 || len(snap.Wishes[0].PriceHistory) != 2 {
		t.Fatalf("snapshot did not include price history: %+v", snap.Wishes)
	}

	// Deleting latest record rolls current price back to the previous record.
	afterDel, err := store.DeleteWishPriceRecord(ctx, "ws_1", "wp_2")
	if err != nil {
		t.Fatalf("delete price record: %v", err)
	}
	if afterDel.Price != 7499 || len(afterDel.PriceHistory) != 1 {
		t.Fatalf("expected price rollback to 7499, got price=%v len=%d", afterDel.Price, len(afterDel.PriceHistory))
	}

	// ImportSnapshotInsertOnly rejects colliding price record IDs.
	err = store.ImportSnapshotInsertOnly(ctx, model.Snapshot{
		Wishes: []model.WishItem{
			{
				ID:          "ws_other",
				Name:        "Collision Wish",
				Price:       100,
				CreatedDate: "2026-12-01",
				PriceHistory: []model.WishPricePoint{
					{ID: "wp_init", Price: 100, Source: "initial", RecordedAt: "2026-12-01T00:00:00Z"},
				},
			},
		},
	})
	if !errors.Is(err, ErrImportConflict) {
		t.Fatalf("expected ErrImportConflict, got %v", err)
	}

	// Deleting wish cascades price records.
	if err := store.DeleteWish(ctx, "ws_1"); err != nil {
		t.Fatalf("delete wish: %v", err)
	}
	var count int
	if err := conn.QueryRow(`SELECT COUNT(*) FROM wish_price_records WHERE wish_id = 'ws_1'`).Scan(&count); err != nil {
		t.Fatalf("count records: %v", err)
	}
	if count != 0 {
		t.Fatalf("expected 0 cascaded price records, got %d", count)
	}
}
