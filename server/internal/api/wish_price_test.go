package api_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/duwu/server/internal/model"
)

func TestWishPriceRecordsAndCheckEndpoints(t *testing.T) {
	const secret = "test-wish-price-token"
	router := setupTestServer(t, secret)

	// Create wish
	createBody := `{"id":"ws_price_1","name":"Sony XM5","brand":"Sony","category":"数码","price":2199,"targetPrice":1800,"monitorEnabled":true,"createdDate":"2026-12-01","coolDays":14}`
	req := httptest.NewRequest(http.MethodPut, "/api/v1/wishes/ws_price_1", bytes.NewBufferString(createBody))
	req.Header.Set("Authorization", "Bearer "+secret)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("create wish expected 200, got %d: %s", rec.Code, rec.Body.String())
	}

	// Reject negative manual price record
	badReq := httptest.NewRequest(http.MethodPost, "/api/v1/wishes/ws_price_1/price-records", bytes.NewBufferString(`{"price":-10}`))
	badReq.Header.Set("Authorization", "Bearer "+secret)
	badRec := httptest.NewRecorder()
	router.ServeHTTP(badRec, badReq)
	if badRec.Code != http.StatusBadRequest {
		t.Fatalf("expected 400 for negative price, got %d", badRec.Code)
	}

	// Add manual price record hitting target price
	addReq := httptest.NewRequest(http.MethodPost, "/api/v1/wishes/ws_price_1/price-records", bytes.NewBufferString(`{"id":"wp_m1","price":1799,"source":"manual","note":"百亿补贴"}`))
	addReq.Header.Set("Authorization", "Bearer "+secret)
	addRec := httptest.NewRecorder()
	router.ServeHTTP(addRec, addReq)
	if addRec.Code != http.StatusOK {
		t.Fatalf("add record expected 200, got %d: %s", addRec.Code, addRec.Body.String())
	}
	var updated model.WishItem
	if err := json.Unmarshal(addRec.Body.Bytes(), &updated); err != nil {
		t.Fatalf("decode wish: %v", err)
	}
	if updated.Price != 1799 || len(updated.PriceHistory) != 1 {
		t.Fatalf("unexpected wish after adding record: %+v", updated)
	}

	// Check wish price via client WebView snapshot
	checkBody := `{"pageContext":{"finalUrl":"https://item.taobao.com/item.htm?id=1","title":"Sony XM5","pageText":"券后价 ¥1749"}}`
	chkReq := httptest.NewRequest(http.MethodPost, "/api/v1/wishes/ws_price_1/price-check", bytes.NewBufferString(checkBody))
	chkReq.Header.Set("Authorization", "Bearer "+secret)
	chkRec := httptest.NewRecorder()
	router.ServeHTTP(chkRec, chkReq)
	if chkRec.Code != http.StatusOK {
		t.Fatalf("price-check expected 200, got %d: %s", chkRec.Code, chkRec.Body.String())
	}
	var chkResp struct {
		Wish          model.WishItem `json:"wish"`
		TargetReached bool           `json:"targetReached"`
		Result        struct {
			Source string  `json:"source"`
			Price  float64 `json:"price"`
		} `json:"result"`
	}
	if err := json.Unmarshal(chkRec.Body.Bytes(), &chkResp); err != nil {
		t.Fatalf("decode price-check response: %v", err)
	}
	if !chkResp.TargetReached || chkResp.Result.Source != "webview" || chkResp.Wish.Price != 1749 || len(chkResp.Wish.PriceHistory) != 2 {
		t.Fatalf("unexpected price-check response: %+v", chkResp)
	}

	// Delete manual record
	delReq := httptest.NewRequest(http.MethodDelete, "/api/v1/wishes/ws_price_1/price-records/wp_m1", nil)
	delReq.Header.Set("Authorization", "Bearer "+secret)
	delRec := httptest.NewRecorder()
	router.ServeHTTP(delRec, delReq)
	if delRec.Code != http.StatusOK {
		t.Fatalf("delete record expected 200, got %d: %s", delRec.Code, delRec.Body.String())
	}

	// Batch check endpoint returns JSON summary even without Gemini key configured
	allReq := httptest.NewRequest(http.MethodPost, "/api/v1/wishes/price-check-all", nil)
	allReq.Header.Set("Authorization", "Bearer "+secret)
	allRec := httptest.NewRecorder()
	router.ServeHTTP(allRec, allReq)
	if allRec.Code != http.StatusOK {
		t.Fatalf("price-check-all expected 200, got %d: %s", allRec.Code, allRec.Body.String())
	}
}
