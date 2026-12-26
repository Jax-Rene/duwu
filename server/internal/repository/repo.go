package repository

import (
	"context"
	"crypto/rand"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"path"
	"strings"
	"time"

	"github.com/duwu/server/internal/model"
)

var (
	ErrNotFound       = errors.New("not found")
	ErrImportConflict = errors.New("import conflict")
)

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

func encodeReceiptURLs(urls []string) string {
	cleaned := make([]string, 0, len(urls))
	seen := make(map[string]struct{}, len(urls))
	for _, u := range urls {
		u = strings.TrimSpace(u)
		if u == "" {
			continue
		}
		if _, ok := seen[u]; ok {
			continue
		}
		seen[u] = struct{}{}
		cleaned = append(cleaned, u)
	}
	b, err := json.Marshal(cleaned)
	if err != nil {
		return "[]"
	}
	return string(b)
}

func decodeReceiptURLs(raw string) []string {
	raw = strings.TrimSpace(raw)
	if raw == "" || raw == "[]" {
		return []string{}
	}
	var out []string
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		return []string{}
	}
	if out == nil {
		return []string{}
	}
	return out
}

func (s *Store) Snapshot(ctx context.Context) (model.Snapshot, error) {
	items, err := s.ListItems(ctx)
	if err != nil {
		return model.Snapshot{}, err
	}
	wishes, archived, saved, resisted, err := s.ListWishes(ctx)
	if err != nil {
		return model.Snapshot{}, err
	}
	return model.Snapshot{
		ServerTime:     time.Now().UTC(),
		Items:          items,
		Wishes:         wishes,
		ArchivedWishes: archived,
		SavedAmount:    saved,
		ResistedCount:  resisted,
	}, nil
}

func boolToInt(v bool) int {
	if v {
		return 1
	}
	return 0
}

func (s *Store) ListItems(ctx context.Context) ([]model.AssetItem, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, name, brand, category, price, purchase_date, status, room, container,
		       warranty_end, serial_number, channel, note, image_url,
		       receipt_urls, maintenance_days, last_maintained_date,
		       recovered, retired_date, retired_reason, hidden, created_at, updated_at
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
		var receiptJSON, createdStr, updatedStr string
		var hiddenInt int
		if err := rows.Scan(
			&it.ID, &it.Name, &it.Brand, &it.Category, &it.Price, &it.PurchaseDate,
			&it.Status, &it.Room, &it.Container, &it.WarrantyEnd, &it.SerialNumber,
			&it.Channel, &it.Note, &it.ImageURL,
			&receiptJSON, &it.MaintenanceDays, &it.LastMaintainedDate,
			&it.Recovered, &it.RetiredDate, &it.RetiredReason, &hiddenInt, &createdStr, &updatedStr,
		); err != nil {
			return nil, err
		}
		it.Hidden = hiddenInt != 0
		it.ReceiptURLs = decodeReceiptURLs(receiptJSON)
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
	var receiptJSON, createdStr, updatedStr string
	var hiddenInt int
	err := s.db.QueryRowContext(ctx, `
		SELECT id, name, brand, category, price, purchase_date, status, room, container,
		       warranty_end, serial_number, channel, note, image_url,
		       receipt_urls, maintenance_days, last_maintained_date,
		       recovered, retired_date, retired_reason, hidden, created_at, updated_at
		FROM items WHERE id = ?
	`, id).Scan(
		&it.ID, &it.Name, &it.Brand, &it.Category, &it.Price, &it.PurchaseDate,
		&it.Status, &it.Room, &it.Container, &it.WarrantyEnd, &it.SerialNumber,
		&it.Channel, &it.Note, &it.ImageURL,
		&receiptJSON, &it.MaintenanceDays, &it.LastMaintainedDate,
		&it.Recovered, &it.RetiredDate, &it.RetiredReason, &hiddenInt, &createdStr, &updatedStr,
	)
	if errors.Is(err, sql.ErrNoRows) {
		return model.AssetItem{}, ErrNotFound
	}
	if err != nil {
		return model.AssetItem{}, err
	}
	it.Hidden = hiddenInt != 0
	it.ReceiptURLs = decodeReceiptURLs(receiptJSON)
	it.CreatedAt, _ = time.Parse(time.RFC3339, createdStr)
	it.UpdatedAt, _ = time.Parse(time.RFC3339, updatedStr)
	it.Extras = make([]model.ItemExtra, 0)

	rows, err := s.db.QueryContext(ctx, `SELECT id, item_id, name, amount, date FROM item_extras WHERE item_id = ? ORDER BY date ASC, id ASC`, id)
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

type sqlExecer interface {
	ExecContext(ctx context.Context, query string, args ...any) (sql.Result, error)
}

func checkInserted(res sql.Result, insertOnly bool, kind, id string) error {
	if !insertOnly {
		return nil
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n == 0 {
		return fmt.Errorf("%w: %s %s", ErrImportConflict, kind, id)
	}
	return nil
}

func upsertItemTx(ctx context.Context, exec sqlExecer, it model.AssetItem, insertOnly bool) (model.AssetItem, error) {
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
	if it.MaintenanceDays < 0 {
		it.MaintenanceDays = 0
	}
	if it.CreatedAt.IsZero() {
		it.CreatedAt = now
	}
	it.UpdatedAt = now
	receiptJSON := encodeReceiptURLs(it.ReceiptURLs)

	const insertSQL = `
		INSERT INTO items (
			id, name, brand, category, price, purchase_date, status, room, container,
			warranty_end, serial_number, channel, note, image_url,
			receipt_urls, maintenance_days, last_maintained_date,
			recovered, retired_date, retired_reason, hidden, created_at, updated_at
		) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
	query := insertSQL + `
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
			receipt_urls=excluded.receipt_urls,
			maintenance_days=excluded.maintenance_days,
			last_maintained_date=excluded.last_maintained_date,
			recovered=excluded.recovered,
			retired_date=excluded.retired_date,
			retired_reason=excluded.retired_reason,
			hidden=excluded.hidden,
			updated_at=excluded.updated_at`
	if insertOnly {
		query = insertSQL + ` ON CONFLICT(id) DO NOTHING`
	}

	res, err := exec.ExecContext(ctx, query,
		it.ID, it.Name, it.Brand, it.Category, it.Price, it.PurchaseDate,
		string(it.Status), it.Room, it.Container, it.WarrantyEnd, it.SerialNumber,
		it.Channel, it.Note, it.ImageURL,
		receiptJSON, it.MaintenanceDays, it.LastMaintainedDate,
		it.Recovered, it.RetiredDate, it.RetiredReason, boolToInt(it.Hidden),
		it.CreatedAt.Format(time.RFC3339), it.UpdatedAt.Format(time.RFC3339),
	)
	if err != nil {
		return model.AssetItem{}, err
	}
	if err := checkInserted(res, insertOnly, "item", it.ID); err != nil {
		return model.AssetItem{}, err
	}

	if it.Extras != nil {
		if !insertOnly {
			if _, err := exec.ExecContext(ctx, `DELETE FROM item_extras WHERE item_id = ?`, it.ID); err != nil {
				return model.AssetItem{}, err
			}
		}
		extraQuery := `INSERT INTO item_extras (id, item_id, name, amount, date) VALUES (?, ?, ?, ?, ?)`
		if insertOnly {
			extraQuery += ` ON CONFLICT(id) DO NOTHING`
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
			exRes, err := exec.ExecContext(ctx, extraQuery, ex.ID, ex.ItemID, ex.Name, ex.Amount, ex.Date)
			if err != nil {
				return model.AssetItem{}, err
			}
			if err := checkInserted(exRes, insertOnly, "extra", ex.ID); err != nil {
				return model.AssetItem{}, err
			}
		}
	}
	return it, nil
}

func (s *Store) UpsertItem(ctx context.Context, it model.AssetItem) (model.AssetItem, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return model.AssetItem{}, err
	}
	defer tx.Rollback()

	saved, err := upsertItemTx(ctx, tx, it, false)
	if err != nil {
		return model.AssetItem{}, err
	}
	if err := tx.Commit(); err != nil {
		return model.AssetItem{}, err
	}
	return s.GetItem(ctx, saved.ID)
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
		`INSERT INTO item_extras (id, item_id, name, amount, date) VALUES (?, ?, ?, ?, ?)
		 ON CONFLICT(id) DO UPDATE SET name=excluded.name, amount=excluded.amount, date=excluded.date`,
		ex.ID, itemID, ex.Name, ex.Amount, ex.Date,
	)
	if err != nil {
		return model.AssetItem{}, err
	}
	_, _ = s.db.ExecContext(ctx, `UPDATE items SET updated_at = ? WHERE id = ?`, time.Now().UTC().Format(time.RFC3339), itemID)
	return s.GetItem(ctx, itemID)
}

func (s *Store) UpdateExtra(ctx context.Context, itemID string, ex model.ItemExtra) (model.AssetItem, error) {
	if ex.Date == "" {
		ex.Date = time.Now().UTC().Format("2006-01-02")
	}
	res, err := s.db.ExecContext(ctx,
		`UPDATE item_extras SET name = ?, amount = ?, date = ? WHERE id = ? AND item_id = ?`,
		ex.Name, ex.Amount, ex.Date, ex.ID, itemID,
	)
	if err != nil {
		return model.AssetItem{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return model.AssetItem{}, ErrNotFound
	}
	_, _ = s.db.ExecContext(ctx, `UPDATE items SET updated_at = ? WHERE id = ?`, time.Now().UTC().Format(time.RFC3339), itemID)
	return s.GetItem(ctx, itemID)
}

func (s *Store) DeleteExtra(ctx context.Context, itemID, extraID string) (model.AssetItem, error) {
	res, err := s.db.ExecContext(ctx, `DELETE FROM item_extras WHERE id = ? AND item_id = ?`, extraID, itemID)
	if err != nil {
		return model.AssetItem{}, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return model.AssetItem{}, ErrNotFound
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

// ---- Space Management ----

func (s *Store) RenameSpace(ctx context.Context, oldRoom, newRoom, oldContainer, newContainer string) (int64, error) {
	now := time.Now().UTC().Format(time.RFC3339)
	oldRoom = strings.TrimSpace(oldRoom)
	newRoom = strings.TrimSpace(newRoom)
	if oldRoom == "" || newRoom == "" {
		return 0, errors.New("oldRoom and newRoom are required")
	}
	var (
		res sql.Result
		err error
	)
	if oldContainer != "" {
		res, err = s.db.ExecContext(ctx, `
			UPDATE items
			SET room = ?, container = ?, updated_at = ?
			WHERE room = ? AND container = ?
		`, newRoom, strings.TrimSpace(newContainer), now, oldRoom, oldContainer)
	} else {
		res, err = s.db.ExecContext(ctx, `
			UPDATE items
			SET room = ?, updated_at = ?
			WHERE room = ?
		`, newRoom, now, oldRoom)
	}
	if err != nil {
		return 0, err
	}
	return res.RowsAffected()
}

func (s *Store) MoveItems(ctx context.Context, itemIDs []string, targetRoom, targetContainer string) (int64, error) {
	targetRoom = strings.TrimSpace(targetRoom)
	if targetRoom == "" || len(itemIDs) == 0 {
		return 0, errors.New("itemIds and room are required")
	}
	now := time.Now().UTC().Format(time.RFC3339)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback()

	var total int64
	for _, id := range itemIDs {
		res, err := tx.ExecContext(ctx, `
			UPDATE items SET room = ?, container = ?, updated_at = ? WHERE id = ?
		`, targetRoom, strings.TrimSpace(targetContainer), now, id)
		if err != nil {
			return 0, err
		}
		n, _ := res.RowsAffected()
		total += n
	}
	if err := tx.Commit(); err != nil {
		return 0, err
	}
	return total, nil
}

// ---- Wishes ----

func (s *Store) ListWishes(ctx context.Context) ([]model.WishItem, []model.WishItem, float64, int, error) {
	rows, err := s.db.QueryContext(ctx, `
		SELECT id, name, brand, category, price, created_date, cool_days, reason, image_url, status, updated_at
		FROM wishes
		ORDER BY created_date DESC, updated_at DESC
	`)
	if err != nil {
		return nil, nil, 0, 0, err
	}
	defer rows.Close()

	waiting := make([]model.WishItem, 0)
	archived := make([]model.WishItem, 0)
	var savedAmount float64
	var resistedCount int

	for rows.Next() {
		var w model.WishItem
		var updatedStr string
		if err := rows.Scan(
			&w.ID, &w.Name, &w.Brand, &w.Category, &w.Price,
			&w.CreatedDate, &w.CoolDays, &w.Reason, &w.ImageURL, &w.Status, &updatedStr,
		); err != nil {
			return nil, nil, 0, 0, err
		}
		w.UpdatedAt, _ = time.Parse(time.RFC3339, updatedStr)
		switch w.Status {
		case model.WishAbandoned:
			savedAmount += w.Price
			resistedCount++
			archived = append(archived, w)
		case model.WishBought:
			archived = append(archived, w)
		case model.WishWaiting:
			waiting = append(waiting, w)
		}
	}
	return waiting, archived, savedAmount, resistedCount, rows.Err()
}

func upsertWishTx(ctx context.Context, exec sqlExecer, w model.WishItem, insertOnly bool) (model.WishItem, error) {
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

	const insertSQL = `
		INSERT INTO wishes (id, name, brand, category, price, created_date, cool_days, reason, image_url, status, updated_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`
	query := insertSQL + `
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
			updated_at=excluded.updated_at`
	if insertOnly {
		query = insertSQL + ` ON CONFLICT(id) DO NOTHING`
	}

	res, err := exec.ExecContext(ctx, query,
		w.ID, w.Name, w.Brand, w.Category, w.Price, w.CreatedDate,
		w.CoolDays, w.Reason, w.ImageURL, string(w.Status), w.UpdatedAt.Format(time.RFC3339),
	)
	if err != nil {
		return model.WishItem{}, err
	}
	if err := checkInserted(res, insertOnly, "wish", w.ID); err != nil {
		return model.WishItem{}, err
	}
	return w, nil
}

func (s *Store) UpsertWish(ctx context.Context, w model.WishItem) (model.WishItem, error) {
	return upsertWishTx(ctx, s.db, w, false)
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

// ReferencedUploadFiles returns basenames of all /uploads/<file> images referenced by items or wishes.
func (s *Store) ReferencedUploadFiles(ctx context.Context) (map[string]bool, error) {
	snapshot, err := s.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	return SnapshotUploadFiles(snapshot), nil
}

// SnapshotUploadFiles keeps the ZIP media list consistent with the exported snapshot.
func SnapshotUploadFiles(snapshot model.Snapshot) map[string]bool {
	refs := make(map[string]bool)
	addRef := func(u string) {
		u = strings.TrimSpace(u)
		if idx := strings.Index(u, "/uploads/"); idx >= 0 {
			rest := u[idx+len("/uploads/"):]
			if q := strings.IndexAny(rest, "?#"); q >= 0 {
				rest = rest[:q]
			}
			base := path.Base(rest)
			if base != "" && base != "." && base != "/" {
				refs[base] = true
			}
		}
	}

	for _, it := range snapshot.Items {
		addRef(it.ImageURL)
		for _, r := range it.ReceiptURLs {
			addRef(r)
		}
	}

	for _, w := range snapshot.Wishes {
		addRef(w.ImageURL)
	}
	for _, w := range snapshot.ArchivedWishes {
		addRef(w.ImageURL)
	}
	return refs
}

// ImportSnapshot merges a backup snapshot atomically inside a single transaction.
func (s *Store) ImportSnapshot(ctx context.Context, snap model.Snapshot) error {
	return s.importSnapshot(ctx, snap, false)
}

// ImportSnapshotInsertOnly inserts only non-colliding snapshot rows atomically inside a single transaction.
func (s *Store) ImportSnapshotInsertOnly(ctx context.Context, snap model.Snapshot) error {
	return s.importSnapshot(ctx, snap, true)
}

func (s *Store) importSnapshot(ctx context.Context, snap model.Snapshot, insertOnly bool) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()

	for _, it := range snap.Items {
		if _, err := upsertItemTx(ctx, tx, it, insertOnly); err != nil {
			return fmt.Errorf("import item %s: %w", it.ID, err)
		}
	}
	for _, w := range snap.Wishes {
		if _, err := upsertWishTx(ctx, tx, w, insertOnly); err != nil {
			return fmt.Errorf("import wish %s: %w", w.ID, err)
		}
	}
	for _, w := range snap.ArchivedWishes {
		if _, err := upsertWishTx(ctx, tx, w, insertOnly); err != nil {
			return fmt.Errorf("import archived wish %s: %w", w.ID, err)
		}
	}
	return tx.Commit()
}
