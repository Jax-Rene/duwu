package ai_test

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/duwu/server/internal/ai"
)

type fixtureRoundTripFunc func(*http.Request) (*http.Response, error)

func (f fixtureRoundTripFunc) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

// newFixtureClient returns an http.Client restricted to the given in-process
// httptest fixture servers so tests never touch external networks.
func newFixtureClient(servers ...*httptest.Server) *http.Client {
	allowed := make(map[string]http.RoundTripper, len(servers))
	for _, srv := range servers {
		if srv == nil {
			continue
		}
		if u, err := url.Parse(srv.URL); err == nil {
			rt := srv.Client().Transport
			if rt == nil {
				rt = http.DefaultTransport
			}
			allowed[u.Host] = rt
		}
	}
	return &http.Client{
		Timeout: 6 * time.Second,
		Transport: fixtureRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			rt, ok := allowed[req.URL.Host]
			if !ok {
				return nil, fmt.Errorf("fixture client blocked unexpected host %q", req.URL.Host)
			}
			return rt.RoundTrip(req)
		}),
	}
}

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
	svc.SetOutboundClientForTest(newFixtureClient(pageSrv))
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
	svc.SetOutboundClientForTest(newFixtureClient(pageSrv))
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

func TestParseEcommerceLinkXiaohongshuCSRShellAndGrounding(t *testing.T) {
	// Mock Xiaohongshu Vue CSR shell page returning only generic <title>小红书</title>
	pageSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<!doctype html><html><head><title>小红书</title><meta name="description" content="小红书 - 你的生活兴趣社区"/></head><body><div id="app"></div></body></html>`))
	}))
	defer pageSrv.Close()

	var (
		capturedPrompt string
		sawSearchTool  bool
	)
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		if tools, ok := req["tools"].([]any); ok {
			for _, tool := range tools {
				if m, ok := tool.(map[string]any); ok && m["type"] == "google_search" {
					sawSearchTool = true
				}
			}
		}
		if inputs, ok := req["input"].([]any); ok && len(inputs) > 0 {
			if part, ok := inputs[0].(map[string]any); ok {
				capturedPrompt, _ = part["text"].(string)
			}
		}

		// Multi-step response: thought + google_search_call + google_search_result + model_output
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "link_xhs",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type":    "thought",
					"content": []map[string]any{{"type": "text", "text": "thinking"}},
				},
				{
					"type":    "google_search_call",
					"content": []map[string]any{{"type": "text", "text": "MVT运动速干长袖"}},
				},
				{
					"type":    "google_search_result",
					"content": []map[string]any{{"type": "text", "text": "lululemon Metal Vent Tech 长袖 680元"}},
				},
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"name":"lululemon MVT 运动速干长袖","brand":"lululemon","category":"穿戴","price":680,"platform":"小红书","room":"卧室","container":"衣柜","reason":"lululemon 经典无缝速干训练长袖"}`,
						},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	svc.SetOutboundClientForTest(newFixtureClient(pageSrv))
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	shareCopy := "【小红书】MVT运动速干长袖 😆 38xkyiZe78L 😆 " + pageSrv.URL + " 点击链接或者复制本条信息打开【小红书app】查看 CZ3581"
	res, err := svc.ParseEcommerceLink(context.Background(), shareCopy, false)
	if err != nil {
		t.Fatalf("parse xhs link failed: %v", err)
	}
	if !sawSearchTool {
		t.Fatalf("expected google_search tool to be sent for CSR shell without price")
	}
	if !strings.Contains(capturedPrompt, "提取出的核心商品线索: MVT运动速干长袖") {
		t.Fatalf("expected extracted title hint in prompt, got:\n%s", capturedPrompt)
	}
	if !strings.Contains(capturedPrompt, "小红书") {
		t.Fatalf("expected platform 小红书 in prompt")
	}
	if strings.Contains(capturedPrompt, "标题: 小红书") {
		t.Fatalf("generic CSR shell title should have been filtered out, got:\n%s", capturedPrompt)
	}
	if strings.Contains(capturedPrompt, "你的生活兴趣社区") {
		t.Fatalf("generic CSR shell description should have been filtered out, got:\n%s", capturedPrompt)
	}
	if res.Name != "lululemon MVT 运动速干长袖" || res.Brand != "lululemon" || res.Category != "穿戴" || res.Price != 680 || res.Platform != "小红书" {
		t.Fatalf("unexpected xhs parse result: %+v", res)
	}
	if !strings.Contains(res.Warning, "原链接未公开商品正文与实拍图") {
		t.Fatalf("expected honest unparsed content warning, got %q", res.Warning)
	}
}

func TestParseEcommerceLinkGoogleSearchFallback(t *testing.T) {
	var attempts []struct {
		model     string
		hasSearch bool
	}
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		model, _ := req["model"].(string)
		_, hasTools := req["tools"]
		attempts = append(attempts, struct {
			model     string
			hasSearch bool
		}{model: model, hasSearch: hasTools})

		if hasTools {
			http.Error(w, `{"error":"tools not supported"}`, http.StatusBadRequest)
			return
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "link_fb",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"name":"lululemon MVT 长袖","brand":"小红书","category":"穿戴","price":680,"platform":"小红书","reason":"经典训练速干长袖"}`,
						},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	res, err := svc.ParseEcommerceLink(context.Background(), "【小红书】MVT运动速干长袖 复制本条信息打开【小红书app】查看 CZ3581", false)
	if err != nil {
		t.Fatalf("expected fallback without tools to succeed, got: %v", err)
	}
	if len(attempts) != 2 || !attempts[0].hasSearch || attempts[1].hasSearch || attempts[0].model != attempts[1].model {
		t.Fatalf("expected search attempt followed by non-search retry on same model, got %+v", attempts)
	}
	// Verify platform name is sanitized out of brand field
	if res.Brand != "自选" {
		t.Fatalf("expected platform name brand to be sanitized to 自选, got %q", res.Brand)
	}
	if res.Room != "卧室" || res.Container != "衣柜" {
		t.Fatalf("unexpected result room/container: %+v", res)
	}
}

func TestParseEcommerceLinkShareCopyCluesAndJSONLD(t *testing.T) {
	// 1. JSON-LD Product metadata suppresses google_search when title + price are present
	ldPage := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>商品详情</title><script type="application/ld+json">{"@context":"https://schema.org","@type":"Product","name":"Salomon XT-6 越野跑鞋","brand":{"@type":"Brand","name":"Salomon"},"description":"经典城市机能跑鞋","image":["https://cdn.example.com/xt6.jpg"],"offers":{"@type":"Offer","price":"1298.00","priceCurrency":"CNY"}}</script></head><body>ok</body></html>`))
	}))
	defer ldPage.Close()

	var (
		capturedPrompts []string
		sawToolsFlags   []bool
	)
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		_, hasTools := req["tools"]
		sawToolsFlags = append(sawToolsFlags, hasTools)
		if inputs, ok := req["input"].([]any); ok && len(inputs) > 0 {
			if part, ok := inputs[0].(map[string]any); ok {
				p, _ := part["text"].(string)
				capturedPrompts = append(capturedPrompts, p)
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "link_clue",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"name":"Salomon XT-6","brand":"Salomon","category":"穿戴","price":1298,"platform":"京东","reason":"经典越野跑鞋"}`,
						},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	svc.SetOutboundClientForTest(newFixtureClient(ldPage))
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	resLD, err := svc.ParseEcommerceLink(context.Background(), ldPage.URL, false)
	if err != nil {
		t.Fatalf("json-ld parse failed: %v", err)
	}
	if sawToolsFlags[0] {
		t.Fatalf("expected google_search skipped when JSON-LD provides title and price")
	}
	if resLD.ImageURL != "https://cdn.example.com/xt6.jpg" {
		t.Fatalf("expected json-ld image extracted, got %q", resLD.ImageURL)
	}
	if !strings.Contains(capturedPrompts[0], "标题: Salomon XT-6 越野跑鞋") || !strings.Contains(capturedPrompts[0], "品牌: Salomon") || !strings.Contains(capturedPrompts[0], "价格: 1298.00") {
		t.Fatalf("expected JSON-LD metadata in prompt, got:\n%s", capturedPrompts[0])
	}

	// 2. Verify share-copy title clue stripping for Taobao, Douyin, and Xianyu
	cases := []struct {
		name     string
		input    string
		wantClue string
	}{
		{
			name:     "taobao",
			input:    "【淘宝】https://e.tb.cn/h.g8abc CZ3457 「索尼WH-1000XM5头戴式降噪耳机」 点击链接直接打开 或者 淘宝搜索直接打开",
			wantClue: "提取出的核心商品线索: 索尼WH-1000XM5头戴式降噪耳机",
		},
		{
			name:     "douyin",
			input:    "8.92 复制打开抖音商城，看看【好物】https://v.douyin.com/iR123/",
			wantClue: "提取出的核心商品线索: 好物",
		},
		{
			name:     "xianyu",
			input:    "【闲鱼】https://m.tb.cn/h.abc123 「出99新富士X100VI银色 国行在保 11390」 点击链接直接打开",
			wantClue: "提取出的核心商品线索: 出99新富士X100VI银色 国行在保 11390",
		},
	}

	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			before := len(capturedPrompts)
			_, err := svc.ParseEcommerceLink(context.Background(), tc.input, false)
			if err != nil {
				t.Fatalf("parse %s failed: %v", tc.name, err)
			}
			if len(capturedPrompts) <= before {
				t.Fatalf("expected prompt captured for %s", tc.name)
			}
			gotPrompt := capturedPrompts[before]
			if !strings.Contains(gotPrompt, tc.wantClue) {
				t.Fatalf("for %s expected prompt to contain %q, got:\n%s", tc.name, tc.wantClue, gotPrompt)
			}
		})
	}
}

func TestParseEcommerceLinkMultimodalClientContextAndPhotoToSticker(t *testing.T) {
	// Valid >256-byte JPEG payload so image downloader accepts it as a real product image.
	realProductJpeg := append([]byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}, make([]byte, 400)...)
	fakeStickerJpeg := append([]byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}, make([]byte, 128)...)
	fakeStickerB64 := base64.StdEncoding.EncodeToString(fakeStickerJpeg)

	imgSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(realProductJpeg)
	}))
	defer imgSrv.Close()

	var (
		visionSawImage   bool
		visionPromptText string
		stickerSawImage  bool
	)
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		inputs, _ := req["input"].([]any)
		_, isImageGen := req["response_modalities"]

		if isImageGen {
			for _, raw := range inputs {
				if m, ok := raw.(map[string]any); ok && m["type"] == "image" && m["data"] != "" {
					stickerSawImage = true
				}
			}
			_ = json.NewEncoder(w).Encode(map[string]any{
				"id":     "sticker_mm",
				"status": "completed",
				"steps": []map[string]any{
					{
						"type": "model_output",
						"content": []map[string]any{
							{"type": "image", "mime_type": "image/jpeg", "data": fakeStickerB64},
						},
					},
				},
			})
			return
		}

		for _, raw := range inputs {
			if m, ok := raw.(map[string]any); ok {
				if m["type"] == "image" && m["data"] != "" {
					visionSawImage = true
				}
				if m["type"] == "text" {
					visionPromptText, _ = m["text"].(string)
				}
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "vision_mm",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"name":"lululemon MVT 运动速干长袖 炭灰","brand":"lululemon","category":"穿戴","price":680,"platform":"小红书","room":"卧室","container":"衣柜","reason":"无缝编织透气速干长袖，炭灰修身剪裁"}`,
						},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	svc.SetOutboundClientForTest(newFixtureClient(imgSrv))
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	pageCtx := &ai.LinkPageContext{
		FinalURL:  "https://www.xiaohongshu.com/goods-detail/6a87df433ba4d6000150371a",
		Title:     "lululemon Metal Vent Tech 男士运动速干长袖T恤",
		PageText:  "lululemon Metal Vent Tech MVT运动速干长袖\n¥680\n颜色：炭灰色\n面料：无缝网眼透气速干防异味技术",
		ImageURLs: []string{imgSrv.URL + "/mvt_main.jpg"},
	}
	res, err := svc.ParseEcommerceLinkWithContext(
		context.Background(),
		"【小红书】MVT运动速干长袖 😆 38xkyiZe78L 😆 https://xhslink.com/m/4RFuNsUFlgm CZ3581",
		true,
		pageCtx,
	)
	if err != nil {
		t.Fatalf("multimodal parse failed: %v", err)
	}
	if !visionSawImage {
		t.Fatalf("expected Gemini Vision call to receive downloaded product image")
	}
	if !strings.Contains(visionPromptText, "无缝网眼透气速干防异味技术") {
		t.Fatalf("expected full rendered pageText in prompt, got:\n%s", visionPromptText)
	}
	if !stickerSawImage {
		t.Fatalf("expected sticker generation to use downloaded product photo instead of text-only")
	}
	if !res.ContentFetched || !res.ImageFetched {
		t.Fatalf("expected ContentFetched=true and ImageFetched=true, got %+v", res)
	}
	if !strings.HasPrefix(res.ImageURL, "/uploads/") {
		t.Fatalf("expected downloaded product photo cached at /uploads/..., got %q", res.ImageURL)
	}
	if !strings.HasPrefix(res.StickerURL, "/uploads/") {
		t.Fatalf("expected sticker cached at /uploads/..., got %q", res.StickerURL)
	}
}

func TestParseEcommerceLinkSSRInitialStateAndBlockedWarning(t *testing.T) {
	realJpeg := append([]byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}, make([]byte, 400)...)
	imgSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(realJpeg)
	}))
	defer imgSrv.Close()

	// Mock Xiaohongshu SSR note page embedding window.__INITIAL_STATE__
	ssrSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><title>小红书</title></head><body><script>window.__INITIAL_STATE__={"note":{"noteDetailMap":{"abc":{"note":{"title":"实穿测评 lululemon MVT 长袖","desc":"面料轻薄透气，跑步撸铁不闷汗，专柜价680元","imageList":[{"urlDefault":"` + imgSrv.URL + `/note1.jpg"}]}}}},"extra":undefined};</script></body></html>`))
	}))
	defer ssrSrv.Close()

	var sawImage bool
	var capturedPrompt string
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		var req map[string]any
		_ = json.NewDecoder(r.Body).Decode(&req)
		for _, raw := range req["input"].([]any) {
			if m, ok := raw.(map[string]any); ok {
				if m["type"] == "image" {
					sawImage = true
				}
				if m["type"] == "text" {
					capturedPrompt, _ = m["text"].(string)
				}
			}
		}
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "ssr_1",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{"type": "text", "text": `{"name":"lululemon MVT 运动长袖","brand":"lululemon","category":"穿戴","price":680,"platform":"小红书","reason":"轻薄透气，跑步撸铁不闷汗"}`},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	svc.SetOutboundClientForTest(newFixtureClient(ssrSrv, imgSrv))
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	res, err := svc.ParseEcommerceLink(context.Background(), "【小红书】"+ssrSrv.URL, false)
	if err != nil {
		t.Fatalf("ssr parse failed: %v", err)
	}
	if !sawImage || !res.ContentFetched || !res.ImageFetched {
		t.Fatalf("expected SSR state title/desc/image extracted & sent to Vision, got sawImage=%v res=%+v", sawImage, res)
	}
	if !strings.Contains(capturedPrompt, "面料轻薄透气") {
		t.Fatalf("expected SSR desc in prompt, got:\n%s", capturedPrompt)
	}

	// Blocked page context should produce honest login/verification warning without hitting network
	blockedRes, err := svc.ParseEcommerceLinkWithContext(
		context.Background(),
		"【小红书】MVT运动速干长袖 "+ssrSrv.URL+"/blocked",
		false,
		&ai.LinkPageContext{Blocked: true},
	)
	if err != nil {
		t.Fatalf("blocked fallback failed: %v", err)
	}
	if !strings.Contains(blockedRes.Warning, "需登录或触发访问验证") {
		t.Fatalf("expected honest blocked warning, got %q", blockedRes.Warning)
	}
}

func TestParseEcommerceLinkDefaultClientBlocksLocalFixtures(t *testing.T) {
	var pageHits, imgHits atomic.Int32

	localImgSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		imgHits.Add(1)
		w.Header().Set("Content-Type", "image/jpeg")
		_, _ = w.Write(append([]byte{0xFF, 0xD8, 0xFF, 0xE0}, make([]byte, 400)...))
	}))
	defer localImgSrv.Close()

	localPageSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		pageHits.Add(1)
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		_, _ = w.Write([]byte(`<html><head><meta property="og:title" content="Internal Secret"/></head><body>ok</body></html>`))
	}))
	defer localPageSrv.Close()

	// Gemini API client (Service.httpClient) must remain unaffected by outbound link policy.
	aiSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"id":     "default_block_1",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{"type": "text", "text": `{"name":"测试商品","brand":"自选","category":"生活","price":99,"platform":"其他","reason":"仅按文案估算"}`},
					},
				},
			},
		})
	}))
	defer aiSrv.Close()

	svc := ai.NewService(t.TempDir(), t.TempDir())
	_, _ = svc.SaveConfig(ai.Config{APIKey: "AIzaTestKey123456", BaseURL: aiSrv.URL})

	res, err := svc.ParseEcommerceLinkWithContext(
		context.Background(),
		"商品分享 "+localPageSrv.URL+"?token=secret",
		false,
		&ai.LinkPageContext{
			ImageURLs: []string{localImgSrv.URL + "/internal.jpg"},
		},
	)
	if err != nil {
		t.Fatalf("parse link failed: %v", err)
	}
	if pageHits.Load() != 0 {
		t.Fatalf("expected default outbound policy to block local page server, got %d hits", pageHits.Load())
	}
	if imgHits.Load() != 0 {
		t.Fatalf("expected default outbound policy to block local image server, got %d hits", imgHits.Load())
	}
	if res.ContentFetched || res.ImageFetched {
		t.Fatalf("expected ContentFetched=false and ImageFetched=false when blocked, got %+v", res)
	}
}
