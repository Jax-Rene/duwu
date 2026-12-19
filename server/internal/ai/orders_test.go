package ai_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/duwu/server/internal/ai"
)

func TestParseOrderScreenshotMultiPlatform(t *testing.T) {
	fakeJpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		model, _ := req["model"].(string)

		if model == "gemini-4-hydrogen" {
			// Simulate transient 503 on primary to verify vision fallback on parse-orders
			http.Error(w, "service_unavailable", http.StatusServiceUnavailable)
			return
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "orders_1",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": "```json\n" + `{
  "platform": "JD",
  "orders": [
    {
      "name": "松下 LUMIX S 50mm F1.8 镜头",
      "brand": "松下",
      "category": "摄影器材",
      "price": "¥2,499.00",
      "purchaseDate": "2026-11-11",
      "platform": "京东自营",
      "orderStatus": "completed",
      "isConsumable": false,
      "room": "书房",
      "container": "防潮箱",
      "note": "京东自营购入，全画幅定焦镜头。"
    },
    {
      "name": "农夫山泉矿泉水整箱",
      "brand": "农夫山泉",
      "category": "生活",
      "price": 32.9,
      "purchaseDate": "2026-11-10",
      "platform": "京东",
      "orderStatus": "completed",
      "isConsumable": true,
      "room": "客厅",
      "container": "储物柜",
      "note": "日常饮用水"
    },
    {
      "name": "AirPods Pro 2",
      "brand": "Apple",
      "category": "数码",
      "price": 1399,
      "purchaseDate": "2026-10-08",
      "platform": "转转官方验",
      "orderStatus": "已退款",
      "isConsumable": false,
      "room": "随身",
      "container": "通勤包",
      "note": "转转95新"
    }
  ]
}` + "\n```",
						},
					},
				},
			},
		})
	}))
	defer srv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: srv.URL})

	res, err := svc.ParseOrderScreenshot(context.Background(), fakeJpeg, "image/jpeg")
	if err != nil {
		t.Fatalf("parse orders failed: %v", err)
	}
	if res.Platform != "京东" {
		t.Fatalf("expected normalized platform 京东, got %q", res.Platform)
	}
	if res.VisionModel != "gemini-3.5-flash-lite" {
		t.Fatalf("expected fallback vision model gemini-3.5-flash-lite, got %q", res.VisionModel)
	}
	if len(res.Orders) != 3 {
		t.Fatalf("expected 3 orders, got %d", len(res.Orders))
	}
	if res.Orders[0].Category != "摄影" || res.Orders[0].Price != 2499 || res.Orders[0].Platform != "京东" {
		t.Fatalf("unexpected order[0]: %+v", res.Orders[0])
	}
	if !res.Orders[1].IsConsumable {
		t.Fatalf("expected order[1] consumable")
	}
	if res.Orders[2].OrderStatus != "cancelled" || res.Orders[2].Platform != "转转" {
		t.Fatalf("unexpected order[2]: %+v", res.Orders[2])
	}
}
