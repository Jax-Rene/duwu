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
	"github.com/duwu/server/internal/config"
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
	r, _ := setupTestServerWithUploads(t, token, api.RouterOptions{})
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

	// 1. Embedded Web UI served on / without query-string token assembly
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "渡物") {
		t.Fatalf("expected embedded web console, got %d", rec.Code)
	}
	if strings.Contains(rec.Body.String(), "?token=") {
		t.Fatalf("web console must not append query-string tokens to URLs")
	}

	// 2. Seed upload files (one referenced, one orphan)
	if err := os.WriteFile(filepath.Join(uploadDir, "used.png"), []byte("pngdata"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, "orphan.png"), []byte("junk"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Private upload rejected without token or with query token; allowed with Authorization Bearer header
	req = httptest.NewRequest(http.MethodGet, "/uploads/used.png", nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on private upload without token, got %d", rec.Code)
	}
	req = httptest.NewRequest(http.MethodGet, "/uploads/used.png?token="+secret, nil)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on private upload with query token, got %d", rec.Code)
	}
	req = httptest.NewRequest(http.MethodGet, "/uploads/used.png", nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on private upload with Bearer header, got %d", rec.Code)
	}
	if cc := rec.Header().Get("Cache-Control"); !strings.Contains(cc, "private") || !strings.Contains(cc, "no-store") || strings.Contains(cc, "public") {
		t.Fatalf("expected private no-store Cache-Control, got %q", cc)
	}
	if vary := rec.Header().Get("Vary"); !strings.Contains(vary, "Authorization") {
		t.Fatalf("expected Vary: Authorization on private upload, got %q", vary)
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

func TestUploadsDefaultPrivateDirectoryMissingAndPublicOptIn(t *testing.T) {
	const secret = "uploads-privacy-secret"

	// Default NewRouter must keep uploads private
	conn, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	uploadDir := t.TempDir()
	h := api.NewHandler(repository.New(conn), t.TempDir(), uploadDir)
	privateRouter := api.NewRouter(h, secret, uploadDir)

	if err := os.WriteFile(filepath.Join(uploadDir, "used.png"), []byte("pngbytes"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(uploadDir, "subdir"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, "subdir", "nested.png"), []byte("nested"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, ".hidden.png"), []byte("dotfile"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(uploadDir, "notes.html"), []byte("<html></html>"), 0o644); err != nil {
		t.Fatal(err)
	}

	// Upload a real PNG through /api/v1/uploads and verify generated URL works with Bearer auth
	pngPayload := []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}
	var upBuf bytes.Buffer
	mw := multipart.NewWriter(&upBuf)
	fw, err := mw.CreateFormFile("file", "photo.png")
	if err != nil {
		t.Fatal(err)
	}
	_, _ = fw.Write(pngPayload)
	_ = mw.Close()

	req := httptest.NewRequest(http.MethodPost, "/api/v1/uploads", &upBuf)
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("Content-Type", mw.FormDataContentType())
	rec := httptest.NewRecorder()
	privateRouter.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("upload image failed: %d %s", rec.Code, rec.Body.String())
	}
	var upResp struct {
		URL      string `json:"url"`
		Filename string `json:"filename"`
	}
	if err := json.NewDecoder(rec.Body).Decode(&upResp); err != nil {
		t.Fatalf("decode upload response: %v", err)
	}
	if !strings.HasPrefix(upResp.URL, "/uploads/") || !strings.HasSuffix(upResp.Filename, ".png") {
		t.Fatalf("unexpected upload response: %+v", upResp)
	}

	// Private default: anonymous and query-token requests are rejected
	for _, path := range []string{upResp.URL, upResp.URL + "?token=" + secret, "/uploads/", "/uploads", "/uploads/missing.png"} {
		req = httptest.NewRequest(http.MethodGet, path, nil)
		rec = httptest.NewRecorder()
		privateRouter.ServeHTTP(rec, req)
		if rec.Code != http.StatusUnauthorized {
			t.Fatalf("private default GET %s without Bearer: expected 401, got %d", path, rec.Code)
		}
	}

	// Private default: Bearer header downloads generated upload with private no-store headers
	req = httptest.NewRequest(http.MethodGet, upResp.URL, nil)
	req.Header.Set("Authorization", "Bearer "+secret)
	rec = httptest.NewRecorder()
	privateRouter.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !bytes.Equal(rec.Body.Bytes(), pngPayload) {
		t.Fatalf("private Bearer GET %s: expected 200 with exact bytes, got %d (%d bytes)", upResp.URL, rec.Code, rec.Body.Len())
	}
	if cc := rec.Header().Get("Cache-Control"); cc != "private, no-store" {
		t.Fatalf("expected Cache-Control private, no-store, got %q", cc)
	}
	if vary := rec.Header().Get("Vary"); !strings.Contains(vary, "Authorization") {
		t.Fatalf("expected Vary: Authorization, got %q", vary)
	}
	if nosniff := rec.Header().Get("X-Content-Type-Options"); nosniff != "nosniff" {
		t.Fatalf("expected X-Content-Type-Options: nosniff, got %q", nosniff)
	}

	// Private default: missing files, directory paths, nested paths, dotfiles, non-images all return 404
	for _, path := range []string{
		"/uploads",
		"/uploads/",
		"/uploads/subdir",
		"/uploads/subdir/",
		"/uploads/subdir/nested.png",
		"/uploads/.hidden.png",
		"/uploads/notes.html",
		"/uploads/missing.png",
	} {
		req = httptest.NewRequest(http.MethodGet, path, nil)
		req.Header.Set("Authorization", "Bearer "+secret)
		rec = httptest.NewRecorder()
		privateRouter.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Fatalf("private Bearer GET %s: expected 404, got %d (body=%q)", path, rec.Code, rec.Body.String())
		}
		if strings.Contains(rec.Body.String(), "used.png") || strings.Contains(rec.Body.String(), "<a href=") {
			t.Fatalf("directory listing leaked on %s: %q", path, rec.Body.String())
		}
	}

	// Explicit public opt-in: images are readable anonymously, directories & missing files still 404
	publicRouter := api.NewRouterWithOptions(h, secret, uploadDir, api.RouterOptions{PublicUploads: true})

	req = httptest.NewRequest(http.MethodGet, upResp.URL, nil)
	rec = httptest.NewRecorder()
	publicRouter.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !bytes.Equal(rec.Body.Bytes(), pngPayload) {
		t.Fatalf("public opt-in GET %s: expected 200 with exact bytes, got %d", upResp.URL, rec.Code)
	}
	if cc := rec.Header().Get("Cache-Control"); !strings.Contains(cc, "public") || !strings.Contains(cc, "immutable") {
		t.Fatalf("expected public immutable Cache-Control on public upload, got %q", cc)
	}

	for _, path := range []string{
		"/uploads",
		"/uploads/",
		"/uploads/subdir",
		"/uploads/subdir/",
		"/uploads/subdir/nested.png",
		"/uploads/.hidden.png",
		"/uploads/notes.html",
		"/uploads/missing.png",
	} {
		req = httptest.NewRequest(http.MethodGet, path, nil)
		rec = httptest.NewRecorder()
		publicRouter.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Fatalf("public opt-in GET %s: expected 404, got %d (body=%q)", path, rec.Code, rec.Body.String())
		}
		if strings.Contains(rec.Header().Get("Cache-Control"), "public") {
			t.Fatalf("public 404 on %s must not be marked publicly cacheable, got %q", path, rec.Header().Get("Cache-Control"))
		}
		if strings.Contains(rec.Body.String(), "used.png") || strings.Contains(rec.Body.String(), "<a href=") {
			t.Fatalf("public opt-in leaked directory index on %s: %q", path, rec.Body.String())
		}
	}

	// Public uploads opt-in does not weaken API authentication
	req = httptest.NewRequest(http.MethodGet, "/api/v1/snapshot", nil)
	rec = httptest.NewRecorder()
	publicRouter.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on /api/v1/snapshot even when uploads are public, got %d", rec.Code)
	}
}

func TestAnonymousPathsAndEmptyOrInvalidAuthFailClosed(t *testing.T) {
	invalidTokens := []string{
		"",
		"   ",
		"token with space",
		config.DefaultComposePlaceholderToken,
	}

	for _, tok := range invalidTokens {
		router, uploadDir := setupTestServerWithUploads(t, tok, api.RouterOptions{})
		if err := os.WriteFile(filepath.Join(uploadDir, "used.png"), []byte("pngdata"), 0o644); err != nil {
			t.Fatal(err)
		}

		// Anonymous health and embedded web console paths remain accessible
		for _, anonPath := range []string{"/healthz", "/"} {
			req := httptest.NewRequest(http.MethodGet, anonPath, nil)
			rec := httptest.NewRecorder()
			router.ServeHTTP(rec, req)
			if rec.Code != http.StatusOK {
				t.Fatalf("token=%q anonymous GET %s: expected 200, got %d", tok, anonPath, rec.Code)
			}
		}

		// Protected API and private upload routes must fail closed (never open on empty/invalid token)
		for _, protectedPath := range []string{"/api/v1/snapshot", "/uploads/used.png", "/uploads/"} {
			for _, authHeader := range []string{"", "Bearer ", "Bearer " + tok, "Bearer arbitrary"} {
				req := httptest.NewRequest(http.MethodGet, protectedPath, nil)
				if authHeader != "" {
					req.Header.Set("Authorization", authHeader)
				}
				rec := httptest.NewRecorder()
				router.ServeHTTP(rec, req)
				if rec.Code != http.StatusUnauthorized {
					t.Fatalf("token=%q GET %s auth=%q: expected 401 fail-closed, got %d", tok, protectedPath, authHeader, rec.Code)
				}
			}
		}
	}

	// API routes also reject query-string tokens when a real token is configured
	validRouter := setupTestServer(t, "real-api-token")
	req := httptest.NewRequest(http.MethodGet, "/api/v1/snapshot?token=real-api-token", nil)
	rec := httptest.NewRecorder()
	validRouter.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 401 on /api/v1/snapshot with query token, got %d", rec.Code)
	}
}

func TestBackupImportInsertOnlyHeaderThroughRouter(t *testing.T) {
	const secret = "bind-merge-token"
	router := setupTestServer(t, secret)

	// Seed an existing item that arrived after client preflight.
	seedReq := httptest.NewRequest(http.MethodPost, "/api/v1/items", bytes.NewBufferString(`{"id":"it_race","name":"云端先到物品","price":800}`))
	seedReq.Header.Set("Authorization", "Bearer "+secret)
	seedRec := httptest.NewRecorder()
	router.ServeHTTP(seedRec, seedReq)
	if seedRec.Code != http.StatusCreated {
		t.Fatalf("seed item failed: %d %s", seedRec.Code, seedRec.Body.String())
	}

	// 1. Insert-only header='1' rejects colliding import with 409 and rolls back non-colliding rows.
	collideBody := `{"items":[{"id":"it_local_only","name":"本地新增","price":100},{"id":"it_race","name":"本地旧版","price":1}]}`
	req := httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewBufferString(collideBody))
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("X-Duwu-Insert-Only", "1")
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusConflict {
		t.Fatalf("expected 409 on insert-only collision, got %d: %s", rec.Code, rec.Body.String())
	}

	// Verify rollback via snapshot endpoint.
	snapReq := httptest.NewRequest(http.MethodGet, "/api/v1/snapshot", nil)
	snapReq.Header.Set("Authorization", "Bearer "+secret)
	snapRec := httptest.NewRecorder()
	router.ServeHTTP(snapRec, snapReq)
	var snap model.Snapshot
	if err := json.NewDecoder(snapRec.Body).Decode(&snap); err != nil {
		t.Fatalf("decode snapshot: %v", err)
	}
	if len(snap.Items) != 1 || snap.Items[0].ID != "it_race" || snap.Items[0].Name != "云端先到物品" {
		t.Fatalf("expected rollback preserving server row, got %+v", snap.Items)
	}

	// 2. Insert-only header='1' succeeds for purely new rows.
	newOnlyBody := `{"items":[{"id":"it_local_only","name":"本地新增","price":100}],"wishes":[{"id":"ws_local_only","name":"本地心愿","price":50,"status":"waiting"}]}`
	req = httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewBufferString(newOnlyBody))
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("X-Duwu-Insert-Only", "1")
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on disjoint insert-only merge, got %d: %s", rec.Code, rec.Body.String())
	}

	// 3. Default import (header != '1') still updates existing rows for explicit backup restore.
	updateBody := `{"items":[{"id":"it_race","name":"备份恢复更新","price":900}]}`
	req = httptest.NewRequest(http.MethodPost, "/api/v1/backup/import", bytes.NewBufferString(updateBody))
	req.Header.Set("Authorization", "Bearer "+secret)
	req.Header.Set("X-Duwu-Insert-Only", "0")
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 on default import update, got %d: %s", rec.Code, rec.Body.String())
	}
	var updated model.Snapshot
	if err := json.NewDecoder(rec.Body).Decode(&updated); err != nil {
		t.Fatalf("decode updated snapshot: %v", err)
	}
	foundUpdated := false
	for _, it := range updated.Items {
		if it.ID == "it_race" && it.Name == "备份恢复更新" && it.Price == 900 {
			foundUpdated = true
		}
	}
	if !foundUpdated || len(updated.Items) != 2 {
		t.Fatalf("expected updated it_race alongside it_local_only, got %+v", updated.Items)
	}
}

func TestSingleWriteAmountAndFieldValidation(t *testing.T) {
	const secret = "amount-guard-token"
	router := setupTestServer(t, secret)

	doReq := func(method, target, body string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(method, target, bytes.NewBufferString(body))
		req.Header.Set("Authorization", "Bearer "+secret)
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	// Seed one item and one extra for update/retire tests.
	seedRec := doReq(http.MethodPost, "/api/v1/items", `{"id":"it_seed","name":"种子物品","price":100,"extras":[{"id":"ex_seed","name":"配件","amount":10}]}`)
	if seedRec.Code != http.StatusCreated {
		t.Fatalf("seed item failed: %d %s", seedRec.Code, seedRec.Body.String())
	}

	cases := []struct {
		name     string
		method   string
		path     string
		body     string
		wantCode int
	}{
		// Item create/update rejections
		{"create_item_negative_price", http.MethodPost, "/api/v1/items", `{"name":"负价物品","price":-0.01}`, http.StatusBadRequest},
		{"create_item_negative_recovered", http.MethodPost, "/api/v1/items", `{"name":"负回血","price":10,"recovered":-1}`, http.StatusBadRequest},
		{"create_item_negative_maint_days", http.MethodPost, "/api/v1/items", `{"name":"负保养","price":10,"maintenanceDays":-3}`, http.StatusBadRequest},
		{"create_item_negative_extra", http.MethodPost, "/api/v1/items", `{"name":"负支出","price":10,"extras":[{"name":"坏配件","amount":-5}]}`, http.StatusBadRequest},
		{"create_item_duplicate_extra_id", http.MethodPost, "/api/v1/items", `{"name":"重复支出","price":10,"extras":[{"id":"ex_d","name":"A","amount":1},{"id":"ex_d","name":"B","amount":2}]}`, http.StatusConflict},
		{"update_item_negative_price", http.MethodPut, "/api/v1/items/it_seed", `{"name":"种子物品","price":-10}`, http.StatusBadRequest},

		// Item create/update valid zero & decimal cases
		{"create_item_zero_defaults", http.MethodPost, "/api/v1/items", `{"id":"it_zero","name":"免费赠品","price":0,"recovered":0,"maintenanceDays":0,"extras":[{"name":"附赠","amount":0}]}`, http.StatusCreated},
		{"create_item_decimal_price", http.MethodPost, "/api/v1/items", `{"id":"it_dec","name":"小数物品","price":19.99,"recovered":5.5,"extras":[{"name":"贴膜","amount":0.99}]}`, http.StatusCreated},
		{"update_item_zero_price", http.MethodPut, "/api/v1/items/it_zero", `{"name":"免费赠品","price":0,"maintenanceDays":0}`, http.StatusOK},
		{"update_item_decimal_price", http.MethodPut, "/api/v1/items/it_dec", `{"name":"小数物品","price":88.88}`, http.StatusOK},

		// Extra add/update validation
		{"add_extra_negative", http.MethodPost, "/api/v1/items/it_seed/extras", `{"name":"负支出","amount":-1}`, http.StatusBadRequest},
		{"add_extra_zero", http.MethodPost, "/api/v1/items/it_seed/extras", `{"name":"零支出","amount":0}`, http.StatusBadRequest},
		{"add_extra_decimal", http.MethodPost, "/api/v1/items/it_seed/extras", `{"id":"ex_dec","name":"小数支出","amount":12.34}`, http.StatusOK},
		{"update_extra_negative", http.MethodPut, "/api/v1/items/it_seed/extras/ex_seed", `{"name":"配件","amount":-2}`, http.StatusBadRequest},
		{"update_extra_zero", http.MethodPut, "/api/v1/items/it_seed/extras/ex_seed", `{"name":"配件","amount":0}`, http.StatusBadRequest},
		{"update_extra_decimal", http.MethodPut, "/api/v1/items/it_seed/extras/ex_seed", `{"name":"配件","amount":15.75}`, http.StatusOK},

		// Retire validation
		{"retire_negative_recovered", http.MethodPost, "/api/v1/items/it_seed/retire", `{"recovered":-0.01,"reason":"异常"}`, http.StatusBadRequest},
		{"retire_zero_recovered", http.MethodPost, "/api/v1/items/it_zero/retire", `{"recovered":0,"reason":"丢弃"}`, http.StatusOK},
		{"retire_decimal_recovered", http.MethodPost, "/api/v1/items/it_dec/retire", `{"recovered":123.45,"reason":"转卖"}`, http.StatusOK},

		// Wish validation
		{"create_wish_negative_price", http.MethodPost, "/api/v1/wishes", `{"name":"负价心愿","price":-10}`, http.StatusBadRequest},
		{"create_wish_negative_cool_days", http.MethodPost, "/api/v1/wishes", `{"name":"负冷静期","price":50,"coolDays":-1}`, http.StatusBadRequest},
		{"create_wish_zero_defaults", http.MethodPost, "/api/v1/wishes", `{"id":"ws_zero","name":"零元心愿","price":0,"coolDays":0}`, http.StatusOK},
		{"update_wish_negative_price", http.MethodPut, "/api/v1/wishes/ws_zero", `{"name":"零元心愿","price":-0.5}`, http.StatusBadRequest},
		{"update_wish_decimal_price", http.MethodPut, "/api/v1/wishes/ws_zero", `{"name":"小数心愿","price":59.9,"coolDays":7}`, http.StatusOK},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := doReq(tc.method, tc.path, tc.body)
			if rec.Code != tc.wantCode {
				t.Fatalf("%s (%s %s): expected %d, got %d: %s", tc.name, tc.method, tc.path, tc.wantCode, rec.Code, rec.Body.String())
			}
		})
	}

	// Verify rejected update & retire left it_seed intact and active.
	snapRec := doReq(http.MethodGet, "/api/v1/snapshot", "")
	if snapRec.Code != http.StatusOK {
		t.Fatalf("get snapshot failed: %d", snapRec.Code)
	}
	var snap model.Snapshot
	if err := json.NewDecoder(snapRec.Body).Decode(&snap); err != nil {
		t.Fatalf("decode snapshot: %v", err)
	}
	var seedItem *model.AssetItem
	for i := range snap.Items {
		if snap.Items[i].ID == "it_seed" {
			seedItem = &snap.Items[i]
			break
		}
	}
	if seedItem == nil || seedItem.Price != 100 || seedItem.Status != model.StatusActive || seedItem.Recovered != 0 {
		t.Fatalf("expected it_seed untouched after rejected negative requests, got %+v", seedItem)
	}

	// Verify embedded Web console enforces min="0" on price input and JS guard.
	webRec := httptest.NewRecorder()
	router.ServeHTTP(webRec, httptest.NewRequest(http.MethodGet, "/", nil))
	if webRec.Code != http.StatusOK {
		t.Fatalf("GET / failed: %d", webRec.Code)
	}
	html := webRec.Body.String()
	if !strings.Contains(html, `id="ePrice" type="number" min="0" step="0.01"`) {
		t.Fatalf("expected Web edit modal ePrice input to enforce min=\"0\" step=\"0.01\"")
	}
	if !strings.Contains(html, "parseNonNegativeNumberInput") {
		t.Fatalf("expected Web edit modal save handler to validate non-negative numeric inputs")
	}
}
