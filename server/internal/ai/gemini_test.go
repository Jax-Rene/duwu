package ai_test

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/duwu/server/internal/ai"
)

func TestRecognizeAndIllustrateWithFallback(t *testing.T) {
	fakeJpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}
	fakeB64 := base64.StdEncoding.EncodeToString(fakeJpeg)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("x-goog-api-key") != "AIzaTestKey123456" {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		model, _ := req["model"].(string)

		switch model {
		case "gemini-4-hydrogen":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":     "v1_vision",
				"status": "completed",
				"steps": []map[string]any{
					{
						"type": "model_output",
						"content": []map[string]any{
							{
								"type": "text",
								"text": `{"name":"Sony WH-1000XM5","brand":"Sony","category":"数码","estimatedPrice":2199,"room":"书房","container":"桌面","note":"安静耐听的日常降噪耳机。"}`,
							},
						},
					},
				},
			})
		case "gemini-nano-banana-3":
			// Simulate free-tier 403 to verify automatic fallback to nano-banana-2.1
			http.Error(w, "paid tier required", http.StatusForbidden)
		case "gemini-nano-banana-2.1":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":     "v1_img",
				"status": "completed",
				"steps": []map[string]any{
					{
						"type": "model_output",
						"content": []map[string]any{
							{
								"type":      "image",
								"mime_type": "image/jpeg",
								"data":      fakeB64,
							},
						},
					},
				},
			})
		default:
			http.Error(w, "unexpected model "+model, http.StatusBadRequest)
		}
	}))
	defer srv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	pub, err := svc.SaveConfig(ai.Config{
		APIKey:  "AIzaTestKey123456",
		BaseURL: srv.URL,
	})
	if err != nil {
		t.Fatalf("save config: %v", err)
	}
	if !pub.Configured || pub.MaskedKey != "AIza••••3456" {
		t.Fatalf("unexpected public config: %+v", pub)
	}

	res, err := svc.RecognizeAndIllustrate(context.Background(), fakeJpeg, "image/jpeg")
	if err != nil {
		t.Fatalf("recognize failed: %v", err)
	}
	if res.Item.Name != "Sony WH-1000XM5" || res.Item.EstimatedPrice != 2199 {
		t.Fatalf("unexpected item: %+v", res.Item)
	}
	if res.ImageModelUsed != "gemini-nano-banana-2.1" {
		t.Fatalf("expected fallback to gemini-nano-banana-2.1, got %q", res.ImageModelUsed)
	}
	if res.StickerURL == "" || res.OriginalURL == "" {
		t.Fatalf("expected non-empty urls: %+v", res)
	}
}

func TestSubjectRescueAndFlexibleJSON(t *testing.T) {
	fakeJpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}
	rescueJpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x47, 0x01}
	fakeB64 := base64.StdEncoding.EncodeToString(rescueJpeg)

	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		model, _ := req["model"].(string)
		inputs, _ := req["input"].([]any)
		hasImageInput := false
		for _, part := range inputs {
			if m, ok := part.(map[string]any); ok && m["type"] == "image" {
				hasImageInput = true
			}
		}

		if model == "gemini-4-hydrogen" {
			// Return prose-wrapped JSON with string price & unknown brand
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":     "v1_vision",
				"status": "completed",
				"steps": []map[string]any{
					{
						"type": "model_output",
						"content": []map[string]any{
							{
								"type": "text",
								"text": "识别结果如下：\n```json\n{\"name\":\"黑色陶瓷马克杯\",\"brand\":\"未知\",\"category\":\"日用器皿\",\"estimatedPrice\":\"约¥128\",\"purchaseDate\":\"2025年11月8日\",\"channel\":\"京东自营\",\"room\":\"客厅\",\"container\":\"茶几\",\"note\":\"哑光釉面手感温润的日常水杯。\"}\n```",
							},
						},
					},
				},
			})
			return
		}

		// Photo-to-sticker fails on all image models, text-to-sticker rescue succeeds!
		if hasImageInput {
			http.Error(w, "image edit refused", http.StatusServiceUnavailable)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "v1_rescue",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type":      "image",
							"mime_type": "image/jpeg",
							"data":      fakeB64,
						},
					},
				},
			},
		})
	}))
	defer srv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: srv.URL})

	res, err := svc.RecognizeAndIllustrate(context.Background(), fakeJpeg, "image/jpeg")
	if err != nil {
		t.Fatalf("recognize with rescue failed: %v", err)
	}
	if res.Item.Name != "黑色陶瓷马克杯" || res.Item.Brand != "自选" || res.Item.Category != "生活" || res.Item.EstimatedPrice != 128 || res.Item.PurchaseDate != "2025-11-08" || res.Item.Channel != "京东" {
		t.Fatalf("unexpected flexible item: %+v", res.Item)
	}
	if res.StickerURL == "" || res.StickerURL == res.OriginalURL {
		t.Fatalf("expected rescued sticker url, got %+v", res)
	}
}
