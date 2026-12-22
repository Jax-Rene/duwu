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

func TestParseEcommerceLinkShareCopyAndSticker(t *testing.T) {
	fakeJpeg := []byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}
	fakeB64 := base64.StdEncoding.EncodeToString(fakeJpeg)

	// Local mock product page returning public OpenGraph metadata
	pageSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><meta property="og:title" content="富士 X100VI 复古旁轴数码相机 银色 国行"/><meta property="og:description" content="4020万像素 防抖 现货"/></head><body>ok</body></html>`))
	}))
	defer pageSrv.Close()

	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		model, _ := req["model"].(string)

		if model == "gemini-4-hydrogen" {
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":     "link_1",
				"status": "completed",
				"steps": []map[string]any{
					{
						"type": "model_output",
						"content": []map[string]any{
							{
								"type": "text",
								"text": `{"name":"富士 X100VI 复古相机","brand":"Fujifilm","category":"摄影","price":11390,"platform":"闲鱼","reason":"闲鱼99新备选，先冷静两周再决定。"}`,
							},
						},
					},
				},
			})
			return
		}

		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "sticker_1",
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
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	shareCopy := "【闲鱼】" + pageSrv.URL + " 「出99新富士X100VI银色 国行在保 11390」 点击链接直接打开"
	res, err := svc.ParseEcommerceLink(context.Background(), shareCopy, true)
	if err != nil {
		t.Fatalf("parse link failed: %v", err)
	}
	if res.Name != "富士 X100VI 复古相机" || res.Platform != "闲鱼" || res.Price != 11390 {
		t.Fatalf("unexpected link parse result: %+v", res)
	}
	if res.SourceURL != pageSrv.URL {
		t.Fatalf("expected source url %s, got %s", pageSrv.URL, res.SourceURL)
	}
	if res.StickerURL == "" {
		t.Fatalf("expected generated sticker url, got empty")
	}
}

func TestParseEcommerceLinkDewuAndDouyinMall(t *testing.T) {
	pageSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><meta property="og:title" content="Nike Dunk Low 黑白熊猫 42码"/><meta property="og:image" content="https://cdn.example.com/dunk.jpg"/></head><body>ok</body></html>`))
	}))
	defer pageSrv.Close()

	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "link_dewu",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"name":"Nike Dunk Low 黑白熊猫","brand":"Nike","category":"穿戴","price":699,"platform":"得物","room":"玄关","container":"鞋柜","reason":"得物正品入，经典黑白百搭款"}`,
						},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	res, err := svc.ParseEcommerceLink(context.Background(), "【得物App】"+pageSrv.URL+" 点击查看 Nike Dunk Low", false)
	if err != nil {
		t.Fatalf("parse dewu link failed: %v", err)
	}
	if res.Platform != "得物" || res.Room != "玄关" || res.Container != "鞋柜" {
		t.Fatalf("unexpected dewu parse result: %+v", res)
	}
	if res.ImageURL != "https://cdn.example.com/dunk.jpg" {
		t.Fatalf("expected og:image extracted, got %q", res.ImageURL)
	}
}
