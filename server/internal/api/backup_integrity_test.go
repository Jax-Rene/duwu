package api

import (
	"archive/zip"
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"math"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/duwu/server/internal/model"
	"github.com/duwu/server/internal/repository"
	_ "modernc.org/sqlite"
)

func setupIntegrityHandler(t *testing.T) (*Handler, *repository.Store, *sql.DB, string) {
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

	store := repository.New(conn)
	uploadDir := t.TempDir()
	h := NewHandler(store, t.TempDir(), uploadDir)
	return h, store, conn, uploadDir
}

func newMultipartUploadReq(t *testing.T, target, field, filename string, content []byte, extraFields map[string][]byte) *http.Request {
	t.Helper()
	var buf bytes.Buffer
	mw := multipart.NewWriter(&buf)
	for k, v := range extraFields {
		fw, err := mw.CreateFormField(k)
		if err != nil {
			t.Fatalf("create field %s: %v", k, err)
		}
		if _, err := fw.Write(v); err != nil {
			t.Fatalf("write field %s: %v", k, err)
		}
	}
	if field != "" {
		fw, err := mw.CreateFormFile(field, filename)
		if err != nil {
			t.Fatalf("create form file: %v", err)
		}
		if _, err := fw.Write(content); err != nil {
			t.Fatalf("write form file: %v", err)
		}
	}
	if err := mw.Close(); err != nil {
		t.Fatalf("close multipart: %v", err)
	}
	req := httptest.NewRequest(http.MethodPost, target, &buf)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	return req
}

type zipEntrySpec struct {
	name string
	data []byte
	mode os.FileMode
}

func buildTestZip(t *testing.T, entries []zipEntrySpec) []byte {
	t.Helper()
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	for _, e := range entries {
		var (
			fw  io.Writer
			err error
		)
		if e.mode != 0 {
			fh := &zip.FileHeader{Name: e.name, Method: zip.Deflate}
			fh.SetMode(e.mode)
			fw, err = zw.CreateHeader(fh)
		} else {
			fw, err = zw.Create(e.name)
		}
		if err != nil {
			t.Fatalf("create zip entry %s: %v", e.name, err)
		}
		if len(e.data) > 0 {
			if _, err := fw.Write(e.data); err != nil {
				t.Fatalf("write zip entry %s: %v", e.name, err)
			}
		}
	}
	if err := zw.Close(); err != nil {
		t.Fatalf("close zip: %v", err)
	}
	return buf.Bytes()
}

func mustSnapshotJSON(t *testing.T, snap model.Snapshot) []byte {
	t.Helper()
	b, err := json.Marshal(snap)
	if err != nil {
		t.Fatalf("marshal snapshot: %v", err)
	}
	return b
}

func assertDirEntries(t *testing.T, dir string, expected map[string][]byte) {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatalf("readdir %s: %v", dir, err)
	}
	if len(entries) != len(expected) {
		names := make([]string, 0, len(entries))
		for _, e := range entries {
			names = append(names, e.Name())
		}
		t.Fatalf("unexpected uploadDir entries: got %v, want %d files", names, len(expected))
	}
	for name, wantBytes := range expected {
		gotBytes, err := os.ReadFile(filepath.Join(dir, name))
		if err != nil {
			t.Fatalf("read %s: %v", name, err)
		}
		if !bytes.Equal(gotBytes, wantBytes) {
			t.Fatalf("file %s content mismatch: got %q, want %q", name, gotBytes, wantBytes)
		}
	}
}

func TestUploadImageValidationAndBounds(t *testing.T) {
	h, _, _, uploadDir := setupIntegrityHandler(t)

	// 1. Non-image with .webp suffix must be rejected (415) without writing files.
	req := newMultipartUploadReq(t, "/api/v1/uploads", "file", "fake.webp", []byte("<html>not webp</html>"), nil)
	rec := httptest.NewRecorder()
	h.UploadImage(rec, req)
	if rec.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("expected 415 for fake .webp, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})

	// 2. Oversized image (+1 byte past 10MiB) must return 413 instead of truncating.
	oversized := make([]byte, maxUploadImageBytes+1)
	copy(oversized, []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'})
	req = newMultipartUploadReq(t, "/api/v1/uploads", "file", "big.png", oversized, nil)
	rec = httptest.NewRecorder()
	h.UploadImage(rec, req)
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for >10MiB image, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})

	// 3. Oversized multipart request body with unknown Content-Length must return 413.
	origFileMax, origReqMax := maxUploadImageBytes, maxUploadImageRequestBytes
	maxUploadImageBytes, maxUploadImageRequestBytes = 256, 512
	t.Cleanup(func() {
		maxUploadImageBytes, maxUploadImageRequestBytes = origFileMax, origReqMax
	})
	req = newMultipartUploadReq(t, "/api/v1/uploads", "file", "small.png", []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}, map[string][]byte{
		"padding": bytes.Repeat([]byte("a"), 1024),
	})
	req.ContentLength = -1
	rec = httptest.NewRecorder()
	h.UploadImage(rec, req)
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for oversized chunked multipart, got %d: %s", rec.Code, rec.Body.String())
	}

	// 4. Valid JPEG, PNG (matching handlers_test fixture), and WebP bytes succeed regardless of filename.
	cases := []struct {
		name    string
		fname   string
		payload []byte
		wantExt string
	}{
		{"jpeg", "photo.bin", []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 'J', 'F', 'I', 'F', 0}, ".jpg"},
		{"png_fixture", "photo.webp", []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}, ".png"},
		{"webp", "photo", []byte("RIFF\x10\x00\x00\x00WEBPVP8 \x00\x00\x00\x00"), ".webp"},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			req := newMultipartUploadReq(t, "/api/v1/uploads", "file", tc.fname, tc.payload, nil)
			rec := httptest.NewRecorder()
			h.UploadImage(rec, req)
			if rec.Code != http.StatusCreated {
				t.Fatalf("expected 201 for %s, got %d: %s", tc.name, rec.Code, rec.Body.String())
			}
			var resp struct {
				URL      string `json:"url"`
				Filename string `json:"filename"`
			}
			if err := json.NewDecoder(rec.Body).Decode(&resp); err != nil {
				t.Fatalf("decode response: %v", err)
			}
			if !strings.HasSuffix(resp.Filename, tc.wantExt) || resp.URL != "/uploads/"+resp.Filename {
				t.Fatalf("unexpected response for %s: %+v", tc.name, resp)
			}
			saved, err := os.ReadFile(filepath.Join(uploadDir, resp.Filename))
			if err != nil || !bytes.Equal(saved, tc.payload) {
				t.Fatalf("saved bytes mismatch for %s: err=%v", tc.name, err)
			}
		})
	}
}

func TestImportBackupZipRejectsInvalidArchivesWithoutTouchingLiveDir(t *testing.T) {
	h, store, _, uploadDir := setupIntegrityHandler(t)
	origContent := []byte("keep-original-image")
	if err := os.WriteFile(filepath.Join(uploadDir, "existing.png"), origContent, 0o644); err != nil {
		t.Fatal(err)
	}

	validSnap := mustSnapshotJSON(t, model.Snapshot{
		Items: []model.AssetItem{{ID: "it_1", Name: "台灯", Price: 199}},
	})
	invalidStatusSnap := mustSnapshotJSON(t, model.Snapshot{
		Items: []model.AssetItem{{ID: "it_bad", Name: "台灯", Status: "invalid"}},
	})

	cases := []struct {
		name     string
		entries  []zipEntrySpec
		wantCode int
	}{
		{"missing_snapshot", []zipEntrySpec{{name: "uploads/new.png", data: []byte("img")}}, http.StatusBadRequest},
		{"corrupt_snapshot", []zipEntrySpec{{name: "uploads/new.png", data: []byte("img")}, {name: "snapshot.json", data: []byte("{broken")}}, http.StatusBadRequest},
		{"invalid_snapshot_status", []zipEntrySpec{{name: "uploads/new.png", data: []byte("img")}, {name: "snapshot.json", data: invalidStatusSnap}}, http.StatusBadRequest},
		{"duplicate_upload_name", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "uploads/dup.png", data: []byte("a")}, {name: "uploads/Dup.png", data: []byte("b")}}, http.StatusBadRequest},
		{"traversal_path", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "../escape.png", data: []byte("x")}}, http.StatusBadRequest},
		{"nested_upload_path", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "uploads/sub/a.png", data: []byte("x")}}, http.StatusBadRequest},
		{"hidden_dotfile", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "uploads/.hidden.png", data: []byte("x")}}, http.StatusBadRequest},
		{"disallowed_extension", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "uploads/evil.html", data: []byte("<html>")}}, http.StatusBadRequest},
		{"unexpected_root_file", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "notes.txt", data: []byte("hi")}}, http.StatusBadRequest},
		{"symlink_entry", []zipEntrySpec{{name: "snapshot.json", data: validSnap}, {name: "uploads/link.png", data: []byte("existing.png"), mode: os.ModeSymlink | 0o777}}, http.StatusBadRequest},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			zipBytes := buildTestZip(t, tc.entries)
			req := newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil)
			rec := httptest.NewRecorder()
			h.ImportBackupZip(rec, req)
			if rec.Code != tc.wantCode {
				t.Fatalf("%s: expected %d, got %d: %s", tc.name, tc.wantCode, rec.Code, rec.Body.String())
			}
			assertDirEntries(t, uploadDir, map[string][]byte{"existing.png": origContent})
			snap, err := store.Snapshot(context.Background())
			if err != nil || len(snap.Items) != 0 {
				t.Fatalf("%s: expected DB untouched, err=%v items=%d", tc.name, err, len(snap.Items))
			}
		})
	}
}

func TestImportBackupZipCaps(t *testing.T) {
	h, _, _, uploadDir := setupIntegrityHandler(t)
	validSnap := mustSnapshotJSON(t, model.Snapshot{
		Items: []model.AssetItem{{ID: "it_cap", Name: "测试物品", Price: 10}},
	})

	origEntries := maxBackupZipEntries
	origFileMax := maxBackupUploadFileBytes
	origTotalMax := maxBackupTotalUncompressedBytes
	origZipMax := maxBackupZipBytes
	origZipReqMax := maxBackupZipRequestBytes
	t.Cleanup(func() {
		maxBackupZipEntries = origEntries
		maxBackupUploadFileBytes = origFileMax
		maxBackupTotalUncompressedBytes = origTotalMax
		maxBackupZipBytes = origZipMax
		maxBackupZipRequestBytes = origZipReqMax
	})

	// 1. Entry count cap
	maxBackupZipEntries = 2
	zipBytes := buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: validSnap},
		{name: "uploads/a.png", data: []byte("a")},
		{name: "uploads/b.png", data: []byte("b")},
	})
	rec := httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for entry cap, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})
	maxBackupZipEntries = origEntries

	// 2. Per-file uncompressed cap
	maxBackupUploadFileBytes = 64
	zipBytes = buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: validSnap},
		{name: "uploads/big.png", data: bytes.Repeat([]byte("x"), 65)},
	})
	rec = httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for per-file cap, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})
	maxBackupUploadFileBytes = origFileMax

	// 3. Aggregate uncompressed cap
	maxBackupTotalUncompressedBytes = int64(len(validSnap)) + 100
	zipBytes = buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: validSnap},
		{name: "uploads/a.png", data: bytes.Repeat([]byte("a"), 60)},
		{name: "uploads/b.png", data: bytes.Repeat([]byte("b"), 60)},
	})
	rec = httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for aggregate cap, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})
	maxBackupTotalUncompressedBytes = origTotalMax

	// 4. Uploaded ZIP stream length cap (+1)
	maxBackupZipBytes = 128
	maxBackupZipRequestBytes = 4096
	zipBytes = buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: validSnap},
		{name: "uploads/a.png", data: bytes.Repeat([]byte("z"), 256)},
	})
	rec = httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
	if rec.Code != http.StatusRequestEntityTooLarge {
		t.Fatalf("expected 413 for zip byte cap, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{})
}

func TestImportBackupZipConflictIdenticalAndDBRollback(t *testing.T) {
	h, store, conn, uploadDir := setupIntegrityHandler(t)
	sameBytes := []byte("identical-original")
	diffBytes := []byte("original-precious-photo")
	if err := os.WriteFile(filepath.Join(uploadDir, "same.png"), sameBytes, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, "diff.png"), diffBytes, 0o644); err != nil {
		t.Fatal(err)
	}

	snapBytes := mustSnapshotJSON(t, model.Snapshot{
		Items: []model.AssetItem{{ID: "it_1", Name: "音响", Price: 1200, ImageURL: "/uploads/same.png"}},
	})

	// 1. Conflicting existing file must fail with 409 and leave live dir & DB untouched.
	conflictZip := buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: snapBytes},
		{name: "uploads/new.png", data: []byte("new-photo")},
		{name: "uploads/diff.png", data: []byte("tampered-different-bytes")},
	})
	rec := httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", conflictZip, nil))
	if rec.Code != http.StatusConflict {
		t.Fatalf("expected 409 on conflicting image, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{
		"same.png": sameBytes,
		"diff.png": diffBytes,
	})
	if s, _ := store.Snapshot(context.Background()); len(s.Items) != 0 {
		t.Fatalf("expected 0 items after conflict, got %d", len(s.Items))
	}

	// 2. Identical existing file is allowed alongside new files.
	okZip := buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: snapBytes},
		{name: "uploads/same.png", data: sameBytes},
		{name: "uploads/new.png", data: []byte("new-photo")},
	})
	rec = httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", okZip, nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 when existing image is identical, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{
		"same.png": sameBytes,
		"diff.png": diffBytes,
		"new.png":  []byte("new-photo"),
	})

	// 3. DB failure during import must roll back newly staged files while preserving existing originals.
	if _, err := conn.Exec(`
		CREATE TRIGGER fail_zip_db_import
		BEFORE INSERT ON wishes
		WHEN NEW.id = 'ws_boom'
		BEGIN
			SELECT RAISE(ABORT, 'forced db failure');
		END;
	`); err != nil {
		t.Fatalf("create trigger: %v", err)
	}
	failingSnap := mustSnapshotJSON(t, model.Snapshot{
		Items:  []model.AssetItem{{ID: "it_rollback", Name: "不应入库", Price: 888}},
		Wishes: []model.WishItem{{ID: "ws_boom", Name: "触发回滚", Price: 100}},
	})
	rollbackZip := buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: failingSnap},
		{name: "uploads/same.png", data: sameBytes},
		{name: "uploads/staged_only.png", data: []byte("must-be-removed")},
	})
	rec = httptest.NewRecorder()
	h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", rollbackZip, nil))
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("expected 500 on DB failure, got %d: %s", rec.Code, rec.Body.String())
	}
	assertDirEntries(t, uploadDir, map[string][]byte{
		"same.png": sameBytes,
		"diff.png": diffBytes,
		"new.png":  []byte("new-photo"),
	})
	snapAfter, err := store.Snapshot(context.Background())
	if err != nil {
		t.Fatalf("read snapshot: %v", err)
	}
	if len(snapAfter.Items) != 1 || snapAfter.Items[0].ID != "it_1" {
		t.Fatalf("expected DB rolled back to prior item only, got %+v", snapAfter.Items)
	}
}

func TestExportImportBackupZipRoundTripFixture(t *testing.T) {
	h1, store1, _, uploadDir1 := setupIntegrityHandler(t)
	fixtureBytes := []byte("pngdata")
	if err := os.WriteFile(filepath.Join(uploadDir1, "used.png"), fixtureBytes, 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := store1.UpsertItem(context.Background(), model.AssetItem{
		ID:       "it_rt",
		Name:     "咖啡机",
		Price:    4200,
		ImageURL: "/uploads/used.png",
	}); err != nil {
		t.Fatalf("seed item: %v", err)
	}

	expRec := httptest.NewRecorder()
	h1.ExportBackupZip(expRec, httptest.NewRequest(http.MethodGet, "/api/v1/backup/export-zip", nil))
	if expRec.Code != http.StatusOK {
		t.Fatalf("export zip failed: %d", expRec.Code)
	}

	h2, store2, _, uploadDir2 := setupIntegrityHandler(t)
	impRec := httptest.NewRecorder()
	h2.ImportBackupZip(impRec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", expRec.Body.Bytes(), nil))
	if impRec.Code != http.StatusOK {
		t.Fatalf("import zip failed: %d %s", impRec.Code, impRec.Body.String())
	}
	assertDirEntries(t, uploadDir2, map[string][]byte{"used.png": fixtureBytes})
	snap, err := store2.Snapshot(context.Background())
	if err != nil || len(snap.Items) != 1 || snap.Items[0].ID != "it_rt" {
		t.Fatalf("unexpected restored snapshot: err=%v snap=%+v", err, snap)
	}
}

func TestImportBackupInsertOnlyGuardAndDefaultMerge(t *testing.T) {
	h, store, conn, _ := setupIntegrityHandler(t)
	ctx := context.Background()

	if _, err := store.UpsertItem(ctx, model.AssetItem{
		ID:    "it_existing",
		Name:  "旧相机",
		Price: 5000,
		Extras: []model.ItemExtra{
			{ID: "ex_existing", Name: "原装电池", Amount: 300, Date: "2025-01-01"},
		},
	}); err != nil {
		t.Fatalf("seed item: %v", err)
	}
	if _, err := store.UpsertWish(ctx, model.WishItem{
		ID:     "ws_existing",
		Name:   "旧待购心愿",
		Price:  100,
		Status: model.WishWaiting,
	}); err != nil {
		t.Fatalf("seed waiting wish: %v", err)
	}
	if _, err := store.UpsertWish(ctx, model.WishItem{
		ID:     "ws_archived",
		Name:   "旧归档心愿",
		Price:  200,
		Status: model.WishAbandoned,
	}); err != nil {
		t.Fatalf("seed archived wish: %v", err)
	}

	postImport := func(snap model.Snapshot, insertOnlyHeader string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewReader(mustSnapshotJSON(t, snap)))
		req.Header.Set("Content-Type", "application/json")
		if insertOnlyHeader != "" {
			req.Header.Set(headerInsertOnly, insertOnlyHeader)
		}
		rec := httptest.NewRecorder()
		h.ImportBackup(rec, req)
		return rec
	}

	assertSeedUnchanged := func(t *testing.T) {
		t.Helper()
		got, err := store.Snapshot(ctx)
		if err != nil {
			t.Fatalf("read snapshot: %v", err)
		}
		if len(got.Items) != 1 || got.Items[0].ID != "it_existing" || got.Items[0].Name != "旧相机" || got.Items[0].Price != 5000 {
			t.Fatalf("expected existing item untouched and new items rolled back, got %+v", got.Items)
		}
		if len(got.Items[0].Extras) != 1 || got.Items[0].Extras[0].ID != "ex_existing" || got.Items[0].Extras[0].Name != "原装电池" {
			t.Fatalf("expected existing extras untouched, got %+v", got.Items[0].Extras)
		}
		if len(got.Wishes) != 1 || got.Wishes[0].ID != "ws_existing" || got.Wishes[0].Name != "旧待购心愿" {
			t.Fatalf("expected existing waiting wish untouched, got %+v", got.Wishes)
		}
		if len(got.ArchivedWishes) != 1 || got.ArchivedWishes[0].ID != "ws_archived" || got.ArchivedWishes[0].Name != "旧归档心愿" {
			t.Fatalf("expected existing archived wish untouched, got %+v", got.ArchivedWishes)
		}
	}

	// 1. Insert-only collisions on items, extras, waiting wishes, archived wishes, and duplicate extra IDs all return 409 and roll back atomically.
	conflictCases := []struct {
		name string
		snap model.Snapshot
	}{
		{
			name: "item_id_collision",
			snap: model.Snapshot{
				Items: []model.AssetItem{
					{ID: "it_new", Name: "不应入库", Price: 99, Extras: []model.ItemExtra{{ID: "ex_new", Name: "新配件", Amount: 10}}},
					{ID: "it_existing", Name: "被覆盖相机", Price: 9999, Extras: []model.ItemExtra{{ID: "ex_rep", Name: "替换电池", Amount: 1}}},
				},
				Wishes: []model.WishItem{{ID: "ws_new", Name: "不应入库心愿", Price: 50}},
			},
		},
		{
			name: "existing_extra_id_collision",
			snap: model.Snapshot{
				Items: []model.AssetItem{
					{ID: "it_new_1", Name: "新物品1", Price: 100, Extras: []model.ItemExtra{{ID: "ex_ok", Name: "正常配件", Amount: 20}}},
					{ID: "it_new_2", Name: "新物品2", Price: 200, Extras: []model.ItemExtra{{ID: "ex_existing", Name: "冲突配件", Amount: 30}}},
				},
			},
		},
		{
			name: "duplicate_extra_id_in_payload",
			snap: model.Snapshot{
				Items: []model.AssetItem{
					{ID: "it_new_1", Name: "新物品1", Price: 100, Extras: []model.ItemExtra{{ID: "ex_dup", Name: "配件1", Amount: 10}}},
					{ID: "it_new_2", Name: "新物品2", Price: 200, Extras: []model.ItemExtra{{ID: "ex_dup", Name: "配件2", Amount: 20}}},
				},
			},
		},
		{
			name: "waiting_wish_collision",
			snap: model.Snapshot{
				Items:  []model.AssetItem{{ID: "it_new", Name: "不应入库", Price: 99}},
				Wishes: []model.WishItem{{ID: "ws_existing", Name: "覆盖待购", Price: 888, Status: model.WishWaiting}},
			},
		},
		{
			name: "archived_wish_collision",
			snap: model.Snapshot{
				Items:          []model.AssetItem{{ID: "it_new", Name: "不应入库", Price: 99}},
				ArchivedWishes: []model.WishItem{{ID: "ws_archived", Name: "覆盖归档", Price: 777, Status: model.WishBought}},
			},
		},
		{
			name: "archived_wish_colliding_via_waiting_list",
			snap: model.Snapshot{
				Items:  []model.AssetItem{{ID: "it_new", Name: "不应入库", Price: 99}},
				Wishes: []model.WishItem{{ID: "ws_archived", Name: "归档改待购", Price: 777, Status: model.WishWaiting}},
			},
		},
	}

	for _, tc := range conflictCases {
		t.Run(tc.name, func(t *testing.T) {
			rec := postImport(tc.snap, "1")
			if rec.Code != http.StatusConflict {
				t.Fatalf("%s: expected 409, got %d: %s", tc.name, rec.Code, rec.Body.String())
			}
			var errResp map[string]string
			if err := json.NewDecoder(rec.Body).Decode(&errResp); err != nil {
				t.Fatalf("%s: decode error json: %v", tc.name, err)
			}
			msg := errResp["error"]
			if msg == "" || !strings.Contains(msg, "冲突") {
				t.Fatalf("%s: expected concise Chinese conflict message, got %q", tc.name, msg)
			}
			lower := strings.ToLower(msg)
			if strings.Contains(lower, "sql") || strings.Contains(lower, "constraint") || strings.Contains(lower, "sqlite") {
				t.Fatalf("%s: raw SQL error leaked in message: %q", tc.name, msg)
			}
			assertSeedUnchanged(t)
		})
	}

	// 2. Direct repository insert-only guard also rejects duplicate item/wish IDs in the same transaction.
	if err := store.ImportSnapshotInsertOnly(ctx, model.Snapshot{
		Items: []model.AssetItem{
			{ID: "it_dup_repo", Name: "物品A", Price: 10},
			{ID: "it_dup_repo", Name: "物品B", Price: 20},
		},
	}); !errors.Is(err, repository.ErrImportConflict) {
		t.Fatalf("expected ErrImportConflict for duplicate item IDs, got %v", err)
	}
	if err := store.ImportSnapshotInsertOnly(ctx, model.Snapshot{
		Wishes:         []model.WishItem{{ID: "ws_dup_repo", Name: "心愿A", Price: 10}},
		ArchivedWishes: []model.WishItem{{ID: "ws_dup_repo", Name: "心愿B", Price: 20, Status: model.WishAbandoned}},
	}); !errors.Is(err, repository.ErrImportConflict) {
		t.Fatalf("expected ErrImportConflict for duplicate wish IDs, got %v", err)
	}
	assertSeedUnchanged(t)

	// 3. Non-conflict SQL failure during insert-only import returns 500 without leaking raw SQL errors and rolls back.
	if _, err := conn.Exec(`
		CREATE TRIGGER fail_insert_only_import
		BEFORE INSERT ON wishes
		WHEN NEW.id = 'ws_boom'
		BEGIN
			SELECT RAISE(ABORT, 'secret_raw_sqlite_error');
		END;
	`); err != nil {
		t.Fatalf("create trigger: %v", err)
	}
	rec := postImport(model.Snapshot{
		Items:  []model.AssetItem{{ID: "it_should_rollback", Name: "回滚物品", Price: 50}},
		Wishes: []model.WishItem{{ID: "ws_boom", Name: "触发失败", Price: 60}},
	}, "1")
	if rec.Code != http.StatusInternalServerError {
		t.Fatalf("expected 500 on non-conflict SQL error, got %d: %s", rec.Code, rec.Body.String())
	}
	if strings.Contains(strings.ToLower(rec.Body.String()), "sqlite") || strings.Contains(rec.Body.String(), "secret_raw") {
		t.Fatalf("raw SQL error leaked on 500: %s", rec.Body.String())
	}
	assertSeedUnchanged(t)

	// 4. Insert-only succeeds when all incoming IDs are new, merging alongside existing data.
	rec = postImport(model.Snapshot{
		Items: []model.AssetItem{
			{
				ID:    "it_local",
				Name:  "本地新物件",
				Price: 1200,
				Extras: []model.ItemExtra{
					{ID: "ex_local", Name: "保护壳", Amount: 80, Date: "2026-01-01"},
				},
			},
		},
		Wishes: []model.WishItem{
			{ID: "ws_local", Name: "本地新心愿", Price: 300, Status: model.WishWaiting},
		},
		ArchivedWishes: []model.WishItem{
			{ID: "ws_local_arch", Name: "本地归档心愿", Price: 400, Status: model.WishBought},
		},
	}, "1")
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for disjoint insert-only merge, got %d: %s", rec.Code, rec.Body.String())
	}
	var merged model.Snapshot
	if err := json.NewDecoder(rec.Body).Decode(&merged); err != nil {
		t.Fatalf("decode merged snapshot: %v", err)
	}
	if len(merged.Items) != 2 || len(merged.Wishes) != 2 || len(merged.ArchivedWishes) != 2 {
		t.Fatalf("expected 2 items, 2 waiting wishes, 2 archived wishes after insert-only merge, got %+v", merged)
	}

	// 5. Default import (without X-Duwu-Insert-Only: 1) preserves upsert/update behavior for explicit backup restore.
	rec = postImport(model.Snapshot{
		Items: []model.AssetItem{
			{
				ID:    "it_existing",
				Name:  "恢复后相机",
				Price: 5500,
				Extras: []model.ItemExtra{
					{ID: "ex_restored", Name: "新电池", Amount: 350, Date: "2026-02-01"},
				},
			},
			{ID: "it_restored_new", Name: "恢复新增物品", Price: 600},
		},
		Wishes: []model.WishItem{
			{ID: "ws_existing", Name: "恢复后待购", Price: 150, Status: model.WishWaiting},
		},
		ArchivedWishes: []model.WishItem{
			{ID: "ws_archived", Name: "恢复后归档", Price: 250, Status: model.WishBought},
		},
	}, "")
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for default backup import update, got %d: %s", rec.Code, rec.Body.String())
	}
	var updated model.Snapshot
	if err := json.NewDecoder(rec.Body).Decode(&updated); err != nil {
		t.Fatalf("decode updated snapshot: %v", err)
	}
	itemsByID := make(map[string]model.AssetItem, len(updated.Items))
	for _, it := range updated.Items {
		itemsByID[it.ID] = it
	}
	if itemsByID["it_existing"].Name != "恢复后相机" || len(itemsByID["it_existing"].Extras) != 1 || itemsByID["it_existing"].Extras[0].ID != "ex_restored" {
		t.Fatalf("expected default import to update existing item and extras, got %+v", itemsByID["it_existing"])
	}
	if itemsByID["it_restored_new"].Name != "恢复新增物品" {
		t.Fatalf("expected default import to add new item, got %+v", itemsByID)
	}
	wishesByID := make(map[string]model.WishItem, len(updated.Wishes)+len(updated.ArchivedWishes))
	for _, w := range updated.Wishes {
		wishesByID[w.ID] = w
	}
	for _, w := range updated.ArchivedWishes {
		wishesByID[w.ID] = w
	}
	if wishesByID["ws_existing"].Name != "恢复后待购" || wishesByID["ws_archived"].Name != "恢复后归档" || wishesByID["ws_archived"].Status != model.WishBought {
		t.Fatalf("expected default import to update existing waiting and archived wishes, got %+v", wishesByID)
	}
}

func TestParallelBackupImportAndCleanupPreserveReferencedPhotos(t *testing.T) {
	h, _, _, dir := setupIntegrityHandler(t)
	image := []byte("camera fixture")
	payload := buildTestZip(t, []zipEntrySpec{
		{name: "snapshot.json", data: mustSnapshotJSON(t, model.Snapshot{
			Items: []model.AssetItem{{ID: "camera", Name: "相机", ImageURL: "/uploads/camera.jpg"}},
		})},
		{name: "uploads/camera.jpg", data: image},
	})
	start := make(chan struct{})
	results := make(chan *httptest.ResponseRecorder, 12)
	for i := range cap(results) {
		req := newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", payload, nil)
		go func() {
			<-start
			out := httptest.NewRecorder()
			if i%2 == 0 {
				h.ImportBackupZip(out, req)
			} else {
				h.CleanupOrphanUploads(out, httptest.NewRequest(http.MethodPost, "/", nil))
			}
			results <- out
		}()
	}
	close(start)
	for range cap(results) {
		if out := <-results; out.Code != http.StatusOK {
			t.Errorf("expected successful import or cleanup, got %d: %s", out.Code, out.Body.String())
		}
	}
	assertDirEntries(t, dir, map[string][]byte{"camera.jpg": image})
}

func TestImportBackupValidationAndDuplicateExtraID(t *testing.T) {
	h, store, _, uploadDir := setupIntegrityHandler(t)
	ctx := context.Background()

	if _, err := store.UpsertItem(ctx, model.AssetItem{
		ID:    "it_seed",
		Name:  "初始物品",
		Price: 100,
		Extras: []model.ItemExtra{
			{ID: "ex_seed", Name: "原装线", Amount: 20, Date: "2026-01-01"},
		},
	}); err != nil {
		t.Fatalf("seed item: %v", err)
	}
	origPhoto := []byte("seed-photo")
	if err := os.WriteFile(filepath.Join(uploadDir, "seed.png"), origPhoto, 0o644); err != nil {
		t.Fatal(err)
	}

	assertUntouched := func(t *testing.T) {
		t.Helper()
		snap, err := store.Snapshot(ctx)
		if err != nil {
			t.Fatalf("read snapshot: %v", err)
		}
		if len(snap.Items) != 1 || snap.Items[0].ID != "it_seed" || snap.Items[0].Price != 100 || len(snap.Items[0].Extras) != 1 {
			t.Fatalf("expected DB untouched, got items=%+v", snap.Items)
		}
		if len(snap.Wishes) != 0 || len(snap.ArchivedWishes) != 0 {
			t.Fatalf("expected no wishes written, got waiting=%+v archived=%+v", snap.Wishes, snap.ArchivedWishes)
		}
		assertDirEntries(t, uploadDir, map[string][]byte{"seed.png": origPhoto})
	}

	invalidCases := []struct {
		name     string
		snap     model.Snapshot
		wantCode int
	}{
		{
			name:     "negative_item_price",
			snap:     model.Snapshot{Items: []model.AssetItem{{ID: "it_bad", Name: "负价物品", Price: -0.01}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_item_recovered",
			snap:     model.Snapshot{Items: []model.AssetItem{{ID: "it_bad", Name: "负回血物品", Price: 100, Recovered: -1}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_maintenance_days",
			snap:     model.Snapshot{Items: []model.AssetItem{{ID: "it_bad", Name: "负保养物品", Price: 100, MaintenanceDays: -7}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name: "negative_extra_amount",
			snap: model.Snapshot{Items: []model.AssetItem{{
				ID:     "it_bad",
				Name:   "负支出物品",
				Price:  100,
				Extras: []model.ItemExtra{{ID: "ex_neg", Name: "负配件", Amount: -0.5}},
			}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_wish_price",
			snap:     model.Snapshot{Wishes: []model.WishItem{{ID: "ws_bad", Name: "负价心愿", Price: -10}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_archived_wish_price",
			snap:     model.Snapshot{ArchivedWishes: []model.WishItem{{ID: "ws_bad", Name: "负价归档", Price: -10, Status: model.WishAbandoned}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_wish_cool_days",
			snap:     model.Snapshot{Wishes: []model.WishItem{{ID: "ws_bad", Name: "负冷静期", Price: 50, CoolDays: -1}}},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_saved_amount",
			snap:     model.Snapshot{Items: []model.AssetItem{}, SavedAmount: -5},
			wantCode: http.StatusBadRequest,
		},
		{
			name:     "negative_resisted_count",
			snap:     model.Snapshot{Items: []model.AssetItem{}, ResistedCount: -1},
			wantCode: http.StatusBadRequest,
		},
		{
			name: "duplicate_extra_id_across_items",
			snap: model.Snapshot{Items: []model.AssetItem{
				{ID: "it_a", Name: "物品A", Price: 100, Extras: []model.ItemExtra{{ID: "ex_dup", Name: "配件A", Amount: 10}}},
				{ID: "it_b", Name: "物品B", Price: 200, Extras: []model.ItemExtra{{ID: "ex_dup", Name: "配件B", Amount: 20}}},
			}},
			wantCode: http.StatusConflict,
		},
		{
			name: "duplicate_extra_id_same_item",
			snap: model.Snapshot{Items: []model.AssetItem{
				{ID: "it_a", Name: "物品A", Price: 100, Extras: []model.ItemExtra{
					{ID: "ex_same", Name: "配件1", Amount: 10},
					{ID: "ex_same", Name: "配件2", Amount: 20},
				}},
			}},
			wantCode: http.StatusConflict,
		},
	}

	for _, tc := range invalidCases {
		t.Run("json_"+tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewReader(mustSnapshotJSON(t, tc.snap)))
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()
			h.ImportBackup(rec, req)
			if rec.Code != tc.wantCode {
				t.Fatalf("json %s: expected %d, got %d: %s", tc.name, tc.wantCode, rec.Code, rec.Body.String())
			}
			assertUntouched(t)
		})
		t.Run("zip_"+tc.name, func(t *testing.T) {
			zipBytes := buildTestZip(t, []zipEntrySpec{
				{name: "snapshot.json", data: mustSnapshotJSON(t, tc.snap)},
				{name: "uploads/new.png", data: []byte("new-image")},
			})
			rec := httptest.NewRecorder()
			h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
			if rec.Code != tc.wantCode {
				t.Fatalf("zip %s: expected %d, got %d: %s", tc.name, tc.wantCode, rec.Code, rec.Body.String())
			}
			assertUntouched(t)
		})
	}

	// Valid boundary cases: legacy zero defaults, empty extra IDs, and decimal amounts must succeed.
	validCases := []struct {
		name string
		snap model.Snapshot
	}{
		{
			name: "legacy_zero_defaults_and_empty_extra_ids",
			snap: model.Snapshot{
				Items: []model.AssetItem{{
					ID:              "it_zero",
					Name:            "赠品",
					Price:           0,
					Recovered:       0,
					MaintenanceDays: 0,
					Extras: []model.ItemExtra{
						{Name: "赠送配件1", Amount: 0},
						{Name: "赠送配件2", Amount: 0},
					},
				}},
				Wishes:        []model.WishItem{{ID: "ws_zero", Name: "待定价心愿", Price: 0, CoolDays: 0}},
				SavedAmount:   0,
				ResistedCount: 0,
			},
		},
		{
			name: "decimal_amounts",
			snap: model.Snapshot{
				Items: []model.AssetItem{{
					ID:              "it_dec",
					Name:            "小数物品",
					Price:           19.99,
					Recovered:       8.5,
					MaintenanceDays: 30,
					Extras:          []model.ItemExtra{{ID: "ex_dec", Name: "贴膜", Amount: 0.01}},
				}},
				Wishes:        []model.WishItem{{ID: "ws_dec", Name: "小数心愿", Price: 299.95, CoolDays: 7}},
				SavedAmount:   12.34,
				ResistedCount: 1,
			},
		},
	}

	for _, tc := range validCases {
		t.Run("json_valid_"+tc.name, func(t *testing.T) {
			req := httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewReader(mustSnapshotJSON(t, tc.snap)))
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()
			h.ImportBackup(rec, req)
			if rec.Code != http.StatusOK {
				t.Fatalf("json valid %s: expected 200, got %d: %s", tc.name, rec.Code, rec.Body.String())
			}
		})
		t.Run("zip_valid_"+tc.name, func(t *testing.T) {
			zipBytes := buildTestZip(t, []zipEntrySpec{
				{name: "snapshot.json", data: mustSnapshotJSON(t, tc.snap)},
			})
			rec := httptest.NewRecorder()
			h.ImportBackupZip(rec, newMultipartUploadReq(t, "/api/v1/backup/import-zip", "file", "backup.zip", zipBytes, nil))
			if rec.Code != http.StatusOK {
				t.Fatalf("zip valid %s: expected 200, got %d: %s", tc.name, rec.Code, rec.Body.String())
			}
		})
	}

	// Non-finite floats must also be rejected directly by amount validators.
	for _, bad := range []float64{math.NaN(), math.Inf(1), math.Inf(-1)} {
		if err := validateNonNegativeAmount(bad, "测试金额"); err == nil {
			t.Fatalf("expected validateNonNegativeAmount(%v) to fail", bad)
		}
		if err := validatePositiveAmount(bad, "测试金额"); err == nil {
			t.Fatalf("expected validatePositiveAmount(%v) to fail", bad)
		}
	}
}
