package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/guiwu/server/internal/api"
	"github.com/guiwu/server/internal/db"
	"github.com/guiwu/server/internal/model"
	"github.com/guiwu/server/internal/repository"
)

func setupTestServer(t *testing.T, token string) http.Handler {
	t.Helper()
	conn, err := db.Open(":memory:")
	if err != nil {
		t.Fatalf("open memory sqlite: %v", err)
	}
	t.Cleanup(func() { _ = conn.Close() })
	store := repository.New(conn)
	h := api.NewHandler(store, t.TempDir(), t.TempDir())
	return api.NewRouter(h, token, t.TempDir())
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
