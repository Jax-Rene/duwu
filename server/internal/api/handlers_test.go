package api_test

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/duwu/server/internal/api"
	"github.com/duwu/server/internal/db"
	"github.com/duwu/server/internal/model"
	"github.com/duwu/server/internal/repository"
)

func setupTestServerWithUploads(t *testing.T, token string, opts api.RouterOptions) (http.Handler, string) {
	t.Helper()
	conn, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	store := repository.New(conn)
	uploadDir := t.TempDir()
	h := api.NewHandler(store, t.TempDir(), uploadDir)
	return api.NewRouterWithOptions(h, token, uploadDir, opts), uploadDir
}

func setupTestServer(t *testing.T, token string) http.Handler {
	r, _ := setupTestServerWithUploads(t, token, api.RouterOptions{PublicUploads: true})
	return r
}

func TestItemLifecycleAndAuth(t *testing.T) {
	const secret = "test-secret-token"
	router := setupTestServer(t, secret)

	// 1. Unauthorized call is rejected
	req := httptest.NewRequest(http.MethodGet, "/api/v1/snapshot", nil)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401, got %d", rec.Code)
	}

	// 2. Create item with Bearer token
	payload := `{"name":"MacBook Pro 14","brand":"Apple","category":"数码","price":16999,"purchaseDate":"2024-11-12","room":"书房","container":"升降桌"}`
	req = httptest.NewRequest(http.MethodPost, "/api/v1/items", bytes.NewBufferString(payload))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("expected 201, got %d: %s", rec.Code, rec.Body.String())
	}

	var created model.AssetItem
	if err := json.NewDecoder(rec.Body).Decode(&created); err != nil {
		t.Fatalf("decode item: %v", err)
	}
	if created.ID == "" || created.Status != model.StatusActive {
		t.Fatalf("unexpected created item: %+v", created)
	}

	// 3. Add extra cost
	req = httptest.NewRequest(http.MethodPost, "/api/v1/items/"+created.ID+"/extras", bytes.NewBufferString(`{"name":"AppleCare+","amount":1999}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on add extra, got %d: %s", rec.Code, rec.Body.String())
	}

	// 4. Retire with recovery
	req = httptest.NewRequest(http.MethodPost, "/api/v1/items/"+created.ID+"/retire", bytes.NewBufferString(`{"recovered":8000,"reason":"转卖"}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on retire, got %d: %s", rec.Code, rec.Body.String())
	}

	// 5. Verify snapshot reflects extras + retired status
	req = httptest.NewRequest(http.MethodGet, "/api/v1/snapshot", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	var snap model.Snapshot
	if err := json.NewDecoder(rec.Body).Decode(&snap); err != nil {
		t.Fatalf("decode snapshot: %v", err)
	}
	if len(snap.Items) != 1 || len(snap.Items[0].Extras) != 1 || snap.Items[0].Status != model.StatusRetired || snap.Items[0].Recovered != 8000 {
		t.Fatalf("unexpected snapshot: %+v", snap)
	}
}

func TestExtrasSpacesBackupCleanupAndWebUI(t *testing.T) {
	const secret = "s3cr3t"
	router, uploadDir := setupTestServerWithUploads(t, secret, api.RouterOptions{PublicUploads: false})

	// 1. Embedded Web UI served on /
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "渡物") {
		t.Fatalf("expected embedded web console, got %d", rec.Code)
	}

	// 2. Seed upload files (one referenced, one orphan)
	if err := os.WriteFile(filepath.Join(uploadDir, "used.png"), []byte("pngdata"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, "orphan.png"), []byte("junk"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Private upload rejected without token, allowed with query token
	req = httptest.NewRequest(http.MethodGet, "/uploads/used.png", nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on private upload without token, got %d", rec.Code)
	}
	req = httptest.NewRequest(http.MethodGet, "/uploads/used.png?token="+secret, nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on private upload with query token, got %d", rec.Code)
	}

	// 3. Create item with receipts & maintenance cycle
	payload := `{"name":"咖啡机","brand":"Breville","category":"家居","price":4200,"purchaseDate":"2025-01-01","room":"厨房","container":"吧台","imageUrl":"/uploads/used.png","receiptUrls":["/uploads/used.png"],"maintenanceDays":90,"lastMaintainedDate":"2026-01-01"}`
	req = httptest.NewRequest(http.MethodPost, "/api/v1/items", bytes.NewBufferString(payload))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("create item failed: %d %s", rec.Code, rec.Body.String())
	}
	var item model.AssetItem
	_ = json.NewDecoder(rec.Body).Decode(&item)
	if item.MaintenanceDays != 90 || len(item.ReceiptURLs) != 1 {
		t.Fatalf("expected maintenance & receipts saved, got %+v", item)
	}

	// 4. Add, update, delete extra
	req = httptest.NewRequest(http.MethodPost, "/api/v1/items/"+item.ID+"/extras", bytes.NewBufferString(`{"id":"ex_1","name":"滤芯","amount":120,"date":"2025-06-01"}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("add extra failed: %d", rec.Code)
	}

	req = httptest.NewRequest(http.MethodPut, "/api/v1/items/"+item.ID+"/extras/ex_1", bytes.NewBufferString(`{"name":"原装滤芯","amount":150,"date":"2025-06-02"}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("update extra failed: %d %s", rec.Code, rec.Body.String())
	}
	_ = json.NewDecoder(rec.Body).Decode(&item)
	if len(item.Extras) != 1 || item.Extras[0].Amount != 150 || item.Extras[0].Name != "原装滤芯" {
		t.Fatalf("unexpected updated extra: %+v", item.Extras)
	}

	req = httptest.NewRequest(http.MethodDelete, "/api/v1/items/"+item.ID+"/extras/ex_1", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("delete extra failed: %d", rec.Code)
	}
	_ = json.NewDecoder(rec.Body).Decode(&item)
	if len(item.Extras) != 0 {
		t.Fatalf("expected 0 extras after delete, got %+v", item.Extras)
	}

	// 5. Rename space & move items
	req = httptest.NewRequest(http.MethodPost, "/api/v1/spaces/rename", bytes.NewBufferString(`{"oldRoom":"厨房","newRoom":"餐厨区"}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("rename space failed: %d", rec.Code)
	}

	req = httptest.NewRequest(http.MethodPost, "/api/v1/spaces/move", bytes.NewBufferString(`{"itemIds":["`+item.ID+`"],"room":"客厅","container":"咖啡角"}`))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("move items failed: %d", rec.Code)
	}

	// 6. Cleanup orphan uploads
	req = httptest.NewRequest(http.MethodPost, "/api/v1/maintenance/cleanup-uploads", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("cleanup uploads failed: %d", rec.Code)
	}
	var cleanRes map[string]any
	_ = json.NewDecoder(rec.Body).Decode(&cleanRes)
	if cleanRes["deletedCount"] != float64(1) || cleanRes["remainingCount"] != float64(1) {
		t.Fatalf("unexpected cleanup result: %+v", cleanRes)
	}

	// 7. Export CSV & Export ZIP & Import ZIP into a fresh server
	req = httptest.NewRequest(http.MethodGet, "/api/v1/backup/export-csv", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "咖啡机") {
		t.Fatalf("export csv failed: %d", rec.Code)
	}

	req = httptest.NewRequest(http.MethodGet, "/api/v1/backup/export-zip", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("export zip failed: %d", rec.Code)
	}
	zipBytes := rec.Body.Bytes()
	zr, err := zip.NewReader(bytes.NewReader(zipBytes), int64(len(zipBytes)))
	if err != nil || len(zr.File) < 2 {
		t.Fatalf("expected valid zip with snapshot + upload, err=%v files=%d", err, len(zr.File))
	}

	// Import into a brand new server
	router2, uploadDir2 := setupTestServerWithUploads(t, secret, api.RouterOptions{PublicUploads: true})
	var bodyBuf bytes.Buffer
	mw := multipart.NewWriter(&bodyBuf)
	fw, _ := mw.CreateFormFile("file", "backup.zip")
	_, _ = fw.Write(zipBytes)
	_ = mw.Close()

	req = httptest.NewRequest(http.MethodPost, "/api/v1/backup/import-zip", &bodyBuf)
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	rec = httptest.NewRecorder()
	router2.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("import zip failed: %d %s", rec.Code, rec.Body.String())
	}
	if _, err := os.Stat(filepath.Join(uploadDir2, "used.png")); err != nil {
		t.Fatalf("expected used.png restored in uploadDir2: %v", err)
	}
}

func TestHiddenItemPersistenceAndCsvIsolation(t *testing.T) {
	const secret = "hidden-token"
	router := setupTestServer(t, secret)

	// Create one public item and one hidden item
	for _, body := range []string{
		`{"name":"公开相机","brand":"Ricoh","category":"摄影","price":6000,"purchaseDate":"2026-01-01","room":"书房","hidden":false}`,
		`{"name":"私密收藏","brand":"Private","category":"其他","price":3000,"purchaseDate":"2026-02-01","room":"卧室","hidden":true}`,
	} {
		req := httptest.NewRequest(http.MethodPost, "/api/v1/items", bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+secret)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusCreated {
			t.Fatalf("create item failed: %d %s", rec.Code, rec.Body.String())
		}
	}

	// Snapshot must include both with accurate hidden flags (for sync & backup)
	req := httptest.NewRequest(http.MethodGet, "/api/v1/snapshot", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	var snap model.Snapshot
	if err := json.NewDecoder(rec.Body).Decode(&snap); err != nil {
		t.Fatalf("decode snapshot: %v", err)
	}
	if len(snap.Items) != 2 {
		t.Fatalf("expected 2 items in snapshot, got %d", len(snap.Items))
	}
	hiddenCount := 0
	for _, it := range snap.Items {
		if it.Name == "私密收藏" && it.Hidden {
			hiddenCount++
		}
	}
	if hiddenCount != 1 {
		t.Fatalf("expected hidden flag persisted on 私密收藏, got %+v", snap.Items)
	}

	// Default CSV export must exclude hidden items
	req = httptest.NewRequest(http.MethodGet, "/api/v1/backup/export-csv", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	csvBody := rec.Body.String()
	if !strings.Contains(csvBody, "公开相机") || strings.Contains(csvBody, "私密收藏") {
		t.Fatalf("expected default CSV to exclude hidden item, got: %s", csvBody)
	}

	// Explicit includeHidden=1 CSV export includes hidden items
	req = httptest.NewRequest(http.MethodGet, "/api/v1/backup/export-csv?includeHidden=1", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if !strings.Contains(rec.Body.String(), "私密收藏") {
		t.Fatalf("expected includeHidden=1 CSV to include hidden item")
	}
}
