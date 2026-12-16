package repository

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/guiwu/server/internal/model"
)

var ErrNotFound = errors.New("not found")

type Store struct {
	db *sql.DB
}

func New(db *sql.DB) *Store {
	return &Store{db: db}
}

func newID(prefix string) string {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return prefix + "_" + hex.EncodeToString(b)
}

func (s *Store) Snapshot(ctx context.Context) (model.Snapshot, error) {
	items, err := s.ListItems(ctx)
	if err != nil {
		return model.Snapshot{}, err
	}
	wishes, saved, resisted, err := s.ListWishes(ctx)
	if err != nil {
		return model.Snapshot{}, err
	}
	return model.Snapshot{
		ServerTime:    time.Now().UTC(),
		Items:         items,
		Wishes:        wishes,
		SavedAmount:   saved,
		ResistedCount: resisted,
	}, nil
}

func (s *Store) ListItems(ctx context.Context) ([]model.AssetItem, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, name, brand, category, price, purchase_date, status, room, container,
		       warranty_end, serial_number, channel, note, image_url,
		       recovered, retired_date, retired_reason, created_at, updated_at
		FROM items
		ORDER BY purchase_date DESC, created_at DESC
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	items := make([]model.AssetItem, 0)
	byID := make(map[string]int)

	for rows.Next() {
		var it model.AssetItem
		var createdStr, updatedStr string
		if err := rows.Scan(
			&it.ID, &it.Name, &it.Brand, &it.Category, &it.Price, &it.PurchaseDate,
			&it.Status, &it.Room, &it.Container, &it.WarrantyEnd, &it.SerialNumber,
			&it.Channel, &it.Note, &it.ImageURL, &it.Recovered, &it.RetiredDate,
			&it.RetiredReason, &createdStr, &updatedStr,
		); err != nil {
			return nil, err
		}
		it.CreatedAt, _ = time.Parse(time.RFC3339, createdStr)
		it.UpdatedAt, _ = time.Parse(time.RFC3339, updatedStr)
		it.Extras = make([]model.ItemExtra, 0)
		byID[it.ID] = len(items)
		items = append(items, it)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}

	extraRows, err := s.db.QueryContext(ctx, `
		SELECT id, item_id, name, amount, date
		FROM item_extras
		ORDER BY date ASC, id ASC
	`)
	if err != nil {
		return nil, err
	}
	defer extraRows.Close()

	for extraRows.Next() {
		var ex model.ItemExtra
		if err := extraRows.Scan(&ex.ID, &ex.ItemID, &ex.Name, &ex.Amount, &ex.Date); err != nil {
			return nil, err
		}
		if idx, ok := byID[ex.ItemID]; ok {
			items[idx].Extras = append(items[idx].Extras, ex)
		}
	}
	return items, extraRows.Err()
}

func (s *Store) GetItem(ctx context.Context, id string) (model.AssetItem, error) {
	var it model.AssetItem
	var createdStr, updatedStr string
	err := s.db.QueryRowContext(ctx, `
		SELECT id, name, brand, category, price, purchase_date, status, room, container,
		       warranty_end, serial_number, channel, note, image_url,
		       recovered, retired_date, retired_reason, created_at, updated_at
		FROM items WHERE id = ?
	`, id).Scan(
		&it.ID, &it.Name, &it.Brand, &it.Category, &it.Price, &it.PurchaseDate,
		&it.Status, &it.Room, &it.Container, &it.WarrantyEnd, &it.SerialNumber,
		&it.Channel, &it.Note, &it.ImageURL, &it.Recovered, &it.RetiredDate,
		&it.RetiredReason, &createdStr, &updatedStr,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return model.AssetItem{}, ErrNotFound
	}
	if err != nil {
		return model.AssetItem{}, err
	}
	it.CreatedAt, _ = time.Parse(time.RFC3339, createdStr)
	it.UpdatedAt, _ = time.Parse(time.RFC3339, updatedStr)
	it.Extras = make([]model.ItemExtra, 0)

	rows, err := s.db.QueryContext(ctx, `SELECT id, item_id, name, amount, date FROM item_extras WHERE item_id = ? ORDER BY date ASC`, id)
	if err != nil {
		return model.AssetItem{}, err
	}
	defer rows.Close()
	for rows.Next() {
		var ex model.ItemExtra
		if err := rows.Scan(&ex.ID, &ex.ItemID, &ex.Name, &ex.Amount, &ex.Date); err != nil {
			return model.AssetItem{}, err
		}
		it.Extras = append(it.Extras, ex)
	}
	return it, rows.Err()
}

func (s *Store) UpsertItem(ctx context.Context, it model.AssetItem) (model.AssetItem, error) {
	now := time.Now().UTC()
	if it.ID == "" {
		it.ID = newID("it")
	}
	if it.Status == "" {
		it.Status = model.StatusActive
	}
	if it.Category == "" {
		it.Category = "数码"
	}
	if it.Room == "" {
		it.Room = "未分类"
	}
	if it.PurchaseDate == "" {
		it.PurchaseDate = now.Format("2006-01-02")
	}
	if it.CreatedAt.IsZero() {
		it.CreatedAt = now
	}
	it.UpdatedAt = now

	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return model.AssetItem{}, err
	}
	defer tx.Rollback()

	_, err = tx.ExecContext(ctx, `
		INSERT INTO items (
			id, name, brand, category, price, purchase_date, status, room, container,
			warranty_end, serial_number, channel, note, image_url,
			recovered, retired_date, retired_reason, created_at, updated_at
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			name=excluded.name,
			brand=excluded.brand,
			category=excluded.category,
			price=excluded.price,
			purchase_date=excluded.purchase_date,
			status=excluded.status,
			room=excluded.room,
			container=excluded.container,
			warranty_end=excluded.warranty_end,
			serial_number=excluded.serial_number,
			channel=excluded.channel,
			note=excluded.note,
			image_url=excluded.image_url,
			recovered=excluded.recovered,
			retired_date=excluded.retired_date,
			retired_reason=excluded.retired_reason,
			updated_at=excluded.updated_at
	`,
		it.ID, it.Name, it.Brand, it.Category, it.Price, it.PurchaseDate,
		string(it.Status), it.Room, it.Container, it.WarrantyEnd, it.SerialNumber,
		it.Channel, it.Note, it.ImageURL, it.Recovered, it.RetiredDate,
		it.RetiredReason, it.CreatedAt.Format(time.RFC3339), it.UpdatedAt.Format(time.RFC3339),
	)
	if err != nil {
		return model.AssetItem{}, err
	}

	if it.Extras != nil {
		if _, err := tx.ExecContext(ctx, `DELETE FROM item_extras WHERE item_id = ?`, it.ID); err != nil {
			return model.AssetItem{}, err
		}
		for i := range it.Extras {
			ex := it.Extras[i]
			if ex.ID == "" {
				ex.ID = newID("ex")
			}
			ex.ItemID = it.ID
			if ex.Date == "" {
				ex.Date = now.Format("2006-01-02")
			}
			it.Extras[i] = ex
			if _, err := tx.ExecContext(ctx,
				`INSERT INTO item_extras (id, item_id, name, amount, date) VALUES (?, ?, ?, ?, ?)`,
				ex.ID, ex.ItemID, ex.Name, ex.Amount, ex.Date,
			); err != nil {
				return model.AssetItem{}, err
			}
		}
	}

	if err := tx.Commit(); err != nil {
		return model.AssetItem{}, err
	}
	return s.GetItem(ctx, it.ID)
}

func (s *Store) AddExtra(ctx context.Context, itemID string, ex model.ItemExtra) (model.AssetItem, error) {
	if _, err := s.GetItem(ctx, itemID); err != nil {
		return model.AssetItem{}, err
	}
	if ex.ID == "" {
		ex.ID = newID("ex")
	}
	if ex.Date == "" {
		ex.Date = time.Now().UTC().Format("2006-01-02")
	}
	_, err := s.db.ExecContext(ctx,
		`INSERT INTO item_extras (id, item_id, name, amount, date) VALUES (?, ?, ?, ?, ?)`,
		ex.ID, itemID, ex.Name, ex.Amount, ex.Date,
	)
	if err != nil {
		return model.AssetItem{}, err
	}
	_, _ = s.db.ExecContext(ctx, `UPDATE items SET updated_at = ? WHERE id = ?`, time.Now().UTC().Format(time.RFC3339), itemID)
	return s.GetItem(ctx, itemID)
}

func (s *Store) RetireItem(ctx context.Context, itemID string, recovered float64, reason, retiredDate string) (model.AssetItem, error) {
	if retiredDate == "" {
		retiredDate = time.Now().UTC().Format("2006-01-02")
	}
	res, err := s.db.ExecContext(ctx, `
		UPDATE items
		SET status = 'retired', recovered = ?, retired_reason = ?, retired_date = ?, updated_at = ?
		WHERE id = ?
	`, recovered, reason, retiredDate, time.Now().UTC().Format(time.RFC3339), itemID)
	if err != nil {
		return model.AssetItem{}, err
	}
	n, _ := res.RowsAffected()
	if n == 0 {
		return model.AssetItem{}, ErrNotFound
	}
	return s.GetItem(ctx, itemID)
}

func (s *Store) DeleteItem(ctx context.Context, id string) error {
	res, err := s.db.ExecContext(ctx, `DELETE FROM items WHERE id = ?`, id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return nil
}

// ---- Wishes ----

func (s *Store) ListWishes(ctx context.Context) ([]model.WishItem, float64, int, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, name, brand, category, price, created_date, cool_days, reason, image_url, status, updated_at
		FROM wishes
		ORDER BY created_date DESC, updated_at DESC
	`)
	if err != nil {
		return nil, 0, 0, err
	}
	defer rows.Close()

	waiting := make([]model.WishItem, 0)
	var savedAmount float64
	var resistedCount int

	for rows.Next() {
		var w model.WishItem
		var updatedStr string
		if err := rows.Scan(
			&w.ID, &w.Name, &w.Brand, &w.Category, &w.Price,
			&w.CreatedDate, &w.CoolDays, &w.Reason, &w.ImageURL, &w.Status, &updatedStr,
		); err != nil {
			return nil, 0, 0, err
		}
		w.UpdatedAt, _ = time.Parse(time.RFC3339, updatedStr)
		switch w.Status {
		case model.WishAbandoned:
			savedAmount += w.Price
			resistedCount++
		case model.WishWaiting:
			waiting = append(waiting, w)
		}
	}
	return waiting, savedAmount, resistedCount, rows.Err()
}

func (s *Store) UpsertWish(ctx context.Context, w model.WishItem) (model.WishItem, error) {
	now := time.Now().UTC()
	if w.ID == "" {
		w.ID = newID("ws")
	}
	if w.CreatedDate == "" {
		w.CreatedDate = now.Format("2006-01-02")
	}
	if w.CoolDays <= 0 {
		w.CoolDays = 14
	}
	if w.Status == "" {
		w.Status = model.WishWaiting
	}
	if w.Category == "" {
		w.Category = "数码"
	}
	w.UpdatedAt = now

	_, err := s.db.ExecContext(ctx, `
		INSERT INTO wishes (id, name, brand, category, price, created_date, cool_days, reason, image_url, status, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			name=excluded.name,
			brand=excluded.brand,
			category=excluded.category,
			price=excluded.price,
			created_date=excluded.created_date,
			cool_days=excluded.cool_days,
			reason=excluded.reason,
			image_url=excluded.image_url,
			status=excluded.status,
			updated_at=excluded.updated_at
	`,
		w.ID, w.Name, w.Brand, w.Category, w.Price, w.CreatedDate,
		w.CoolDays, w.Reason, w.ImageURL, string(w.Status), w.UpdatedAt.Format(time.RFC3339),
	)
	return w, err
}

func (s *Store) UpdateWishStatus(ctx context.Context, id string, status model.WishStatus) error {
	res, err := s.db.ExecContext(ctx, `UPDATE wishes SET status = ?, updated_at = ? WHERE id = ?`,
		string(status), time.Now().UTC().Format(time.RFC3339), id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return nil
}

func (s *Store) DeleteWish(ctx context.Context, id string) error {
	res, err := s.db.ExecContext(ctx, `DELETE FROM wishes WHERE id = ?`, id)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return ErrNotFound
	}
	return nil
}

// ImportSnapshot replaces or merges a backup snapshot cleanly in one transaction.
func (s *Store) ImportSnapshot(ctx context.Context, snap model.Snapshot) error {
	for _, it := range snap.Items {
		if _, err := s.UpsertItem(ctx, it); err != nil {
			return fmt.Errorf("import item %s: %w", it.ID, err)
		}
	}
	for _, w := range snap.Wishes {
		if _, err := s.UpsertWish(ctx, w); err != nil {
			return fmt.Errorf("import wish %s: %w", w.ID, err)
		}
	}
	return nil
}
