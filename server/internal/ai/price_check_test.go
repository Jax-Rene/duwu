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

func TestCheckWishPriceCommaNoiseAndRiskGuards(t *testing.T) {
	t.Setenv("GEMINI_API_KEY", "")
	svc := NewService(t.TempDir(), t.TempDir())

	// 1. Comma-formatted price must never truncate ¥3,499.00 -> 3.
	res := svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:         "富士 X half",
		CurrentPrice: 4999,
		SourceURL:    "https://3.cn/demo",
		PageContext: &LinkPageContext{
			FinalURL: "https://item.m.jd.com/product/123.html",
			Title:    "富士 X half",
			PageText: "新品上线\n¥3,499.00\n现货速发",
		},
	})
	if res.Source != "webview" || res.Price != 3499 {
		t.Fatalf("expected comma price 3499, got %+v", res)
	}

	// 2. Skip coupon/red-packet/installment noise and extract actual JD price.
	res = svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:         "富士 X half",
		CurrentPrice: 3999,
		SourceURL:    "https://3.cn/demo",
		PageContext: &LinkPageContext{
			FinalURL: "https://item.m.jd.com/product/123.html",
			Title:    "富士 X half",
			PageText: "新人领¥3红包\n白条免息 ¥291.58/期\n京东价 ¥3,499.00\n满1000减50",
		},
	})
	if res.Source != "webview" || res.Price != 3499 {
		t.Fatalf("expected clean price 3499 skipping noise, got %+v", res)
	}

	// 3. Implausible drop guard rejects bare ¥3 when current reference is ¥3,499.
	res = svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:         "PS5 Slim",
		CurrentPrice: 3499,
		SourceURL:    "",
		PageContext: &LinkPageContext{
			FinalURL: "https://item.m.jd.com/product/456.html",
			Title:    "PS5 Slim",
			PageText: "运费 ¥3",
		},
	})
	if res.Price != 0 || res.Status != "error" {
		t.Fatalf("expected implausible ¥3 to be rejected, got %+v", res)
	}

	// 4. JD SSR HTML containing "jdPrice":"3499.00" extracts directly.
	jdSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>富士 X-Half</title></head><body><script>var d={"jdPrice":"3499.00","salePrice":"4999.00"};</script></body></html>`))
	}))
	defer jdSrv.Close()
	svc.SetOutboundClientForTest(jdSrv.Client())

	res = svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:         "富士 X half",
		CurrentPrice: 4999,
		SourceURL:    jdSrv.URL,
	})
	if res.Source != "direct" || res.Price != 3499 {
		t.Fatalf("expected direct jdPrice 3499, got %+v", res)
	}

	// 5. JD risk verification title/URL returns blocked: true.
	riskSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>京东验证</title></head><body><script>window.bp_bizid="JDR_shields"</script></body></html>`))
	}))
	defer riskSrv.Close()
	svc.SetOutboundClientForTest(riskSrv.Client())

	res = svc.CheckWishPrice(context.Background(), WishPriceCheckRequest{
		Name:         "PS5 Slim",
		CurrentPrice: 3499,
		SourceURL:    riskSrv.URL,
	})
	if !res.Blocked || res.Status != "blocked" || res.Price != 0 {
		t.Fatalf("expected JD risk page blocked, got %+v", res)
	}
}
