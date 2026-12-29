package ai

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestCheckWishPriceWebViewAndDirectWithoutAPIKey(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	svc := NewService(t.TempDir(), t.TempDir())

	// Tier 1a: Client WebView snapshot extracts price with zero API calls.
	res := svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:      "Sony WH-1000XM5",
		SourceURL: "https://item.taobao.com/item.htm?id=123",
		PageContext: &LinkPageContext{
			FinalURL: "https://item.taobao.com/item.htm?id=123",
			Title:    "Sony WH-1000XM5",
			PageText: "官方旗舰店 券后价 ¥1849 现货速发",
		},
	})
	if res.Source != "webview" || res.Status != "ok" || res.Price != 1849 {
		t.Fatalf("expected webview ok price 1849, got %+v", res)
	}

	// Tier 1b: Public HTTP server metadata extraction via injected test client.
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>Ricoh GR IIIx</title>
			<meta property="og:price:amount" content="6899.00" /></head><body>GR IIIx</body></html>`))
	}))
	defer srv.Close()
	svc.SetOutboundClientForTest(srv.Client())

	res = svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:      "Ricoh GR IIIx",
		SourceURL: srv.URL + "/product",
	})
	if res.Source != "direct" || res.Status != "ok" || res.Price != 6899 {
		t.Fatalf("expected direct ok price 6899, got %+v", res)
	}
}

func TestCheckWishPriceBlockedAndAIFallback(t *testing.T) {
	// Blocked public page without API key returns explicit blocked status.
	blockedSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>安全验证 - 请登录</title></head><body>拖动下方滑块</body></html>`))
	}))
	defer blockedSrv.Close()

	t.Setenv("GEMINI_API_KEY", "")
	svcNoKey := NewService(t.TempDir(), t.TempDir())
	svcNoKey.SetOutboundClientForTest(blockedSrv.Client())

	res := svcNoKey.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:      "Fellow Stagg EKG",
		SourceURL: blockedSrv.URL,
	})
	if res.Status != "blocked" || !res.Blocked || res.Price != 0 {
		t.Fatalf("expected blocked status with no price, got %+v", res)
	}

	// With mocked Gemini API, blocked page degrades transparently to ai_fallback.
	geminiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"price":1199,"channel":"全网均价","note":"参考售价"}`,
						},
					},
				},
			},
		})
	}))
	defer geminiSrv.Close()

	svcAI := NewService(t.TempDir(), t.TempDir())
	svcAI.SetOutboundClientForTest(blockedSrv.Client())
	if _, err := svcAI.SaveConfig(Config{
		APIKey:      "test-key",
		BaseURL:     geminiSrv.URL,
		VisionModel: "gemini-test",
	}); err != nil {
		t.Fatalf("save ai config: %v", err)
	}

	res = svcAI.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:      "Fellow Stagg EKG",
		SourceURL: blockedSrv.URL,
	})
	if res.Source != "ai" || res.Status != "ai_fallback" || !res.Blocked || res.Price != 1199 {
		t.Fatalf("expected ai_fallback price 1199, got %+v", res)
	}
	if !strings.Contains(res.Note, "AI") {
		t.Fatalf("expected transparent AI label in note, got %q", res.Note)
	}
}
