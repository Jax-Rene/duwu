package ai

import (
	"context"
	"encoding/json"
	"fmt"
	"log"
	"strings"
	"time"
)

type WishPriceCheckRequest struct {
	Name         string           `json:"name"`
	Brand        string           `json:"brand,omitempty"`
	Category     string           `json:"category,omitempty"`
	Platform     string           `json:"platform,omitempty"`
	SourceURL    string           `json:"sourceUrl,omitempty"`
	CurrentPrice float64          `json:"currentPrice,omitempty"`
	PageContext  *LinkPageContext `json:"pageContext,omitempty"`
}

type WishPriceCheckResult struct {
	Price       float64 `json:"price"`
	Source      string  `json:"source"` // "webview" | "direct" | "ai" | ""
	Status      string  `json:"status"` // "ok" | "ai_fallback" | "blocked" | "error"
	Message     string  `json:"message"`
	Note        string  `json:"note,omitempty"`
	Platform    string  `json:"platform,omitempty"`
	Blocked     bool    `json:"blocked,omitempty"`
	VisionModel string  `json:"visionModel,omitempty"`
	CheckedAt   string  `json:"checkedAt"`
}

func isPlausibleAutoPrice(candidate, reference float64) bool {
	if candidate <= 0 || candidate >= 500000 {
		return false
	}
	if reference >= 50 && (candidate < reference*0.2 || candidate > reference*5.0) {
		return false
	}
	return true
}

// CheckWishPrice runs a 3-tier non-bypassing price check:
// 1. Client WebView snapshot / public HTTP page metadata extraction (zero AI cost).
// 2. Gemini page-text extraction or Google Search reference price fallback.
// 3. Explicit blocked/error status so the user can log a manual price instead.
func (s *Service) CheckWishPrice(ctx context.Context, req WishPriceCheckRequest) WishPriceCheckResult {
	checkedAt := time.Now().UTC().Format(time.RFC3339)
	sourceURL := strings.TrimSpace(req.SourceURL)
	if extracted := extractFirstURL(sourceURL); extracted != "" {
		sourceURL = extracted
	}

	platform := strings.TrimSpace(req.Platform)
	if platform == "" {
		platform = detectPlatformFromShareText(req.Name, sourceURL)
	}
	if platform == "其他" {
		platform = ""
	}

	// Tier 1a: Client-provided public WebView snapshot.
	var meta pageMeta
	if req.PageContext != nil {
		meta = mergeClientPageContext(meta, req.PageContext)
		if !meta.Blocked && meta.BodyText != "" {
			if hinted := extractPriceFromBodyTextWithHint(meta.BodyText, req.CurrentPrice); hinted > 0 {
				meta.Price = hinted
			}
		}
		if meta.Price > 0 && !meta.Blocked {
			if isPlausibleAutoPrice(meta.Price, req.CurrentPrice) {
				note := "端上页面抓价"
				if platform != "" {
					note = platform + " · 页面抓价"
				}
				return WishPriceCheckResult{
					Price:     roundPrice(meta.Price),
					Source:    "webview",
					Status:    "ok",
					Note:      note,
					Platform:  platform,
					Message:   fmt.Sprintf("已从页面快照读取最新价格 ¥%.0f", roundPrice(meta.Price)),
					CheckedAt: checkedAt,
				}
			}
			log.Printf("[ai] price-check skipped implausible webview price=%.2f ref=%.2f name=%q", meta.Price, req.CurrentPrice, req.Name)
			meta.Price = 0
		}
	}

	// Tier 1b: Server-side public page metadata fetch (never bypasses login/CAPTCHA).
	if sourceURL != "" && !meta.Blocked {
		serverMeta := s.fetchPublicPageMeta(ctx, sourceURL)
		meta = mergePageMeta(meta, serverMeta)
		if meta.Price > 0 && !meta.Blocked {
			if isPlausibleAutoPrice(meta.Price, req.CurrentPrice) {
				note := "公开链接直抓"
				if platform != "" {
					note = platform + " · 公开直抓"
				}
				return WishPriceCheckResult{
					Price:     roundPrice(meta.Price),
					Source:    "direct",
					Status:    "ok",
					Note:      note,
					Platform:  platform,
					Message:   fmt.Sprintf("已从公开商品页读取最新价格 ¥%.0f", roundPrice(meta.Price)),
					CheckedAt: checkedAt,
				}
			}
			log.Printf("[ai] price-check skipped implausible direct price=%.2f ref=%.2f name=%q", meta.Price, req.CurrentPrice, req.Name)
			meta.Price = 0
		}
	}

	// Tier 2: Gemini extraction or Google Search reference price fallback.
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		if meta.Blocked {
			label := platform
			if label == "" {
				label = "商品"
			}
			return WishPriceCheckResult{
				Status:    "blocked",
				Blocked:   true,
				Platform:  platform,
				Message:   fmt.Sprintf("%s页面需登录或验证，且未配置 Gemini API Key，可手动记一笔实价", label),
				CheckedAt: checkedAt,
			}
		}
		return WishPriceCheckResult{
			Status:    "error",
			Platform:  platform,
			Message:   "公开页面未读到明确售价，且未配置 Gemini API Key，可手动记一笔实价",
			CheckedAt: checkedAt,
		}
	}

	subject := strings.TrimSpace(req.Name)
	if req.Brand != "" && req.Brand != "心愿" && req.Brand != "自选" &&
		!strings.Contains(strings.ToLower(subject), strings.ToLower(req.Brand)) {
		subject = strings.TrimSpace(req.Brand + " " + subject)
	}
	if subject == "" {
		return WishPriceCheckResult{
			Status:    "error",
			Platform:  platform,
			Message:   "心愿名称为空，无法检索参考价格",
			CheckedAt: checkedAt,
		}
	}

	pageSnippet := buildPageSnippet(meta)
	attempts := make([]bool, 0, 2)
	if pageSnippet != "" && !meta.Blocked {
		attempts = append(attempts, false)
	}
	attempts = append(attempts, true)

	candidates := []string{cfg.VisionModel}
	for _, fb := range visionFallbacks {
		if fb != cfg.VisionModel {
			candidates = append(candidates, fb)
		}
	}

	schema := map[string]any{
		"type":      "text",
		"mime_type": "application/json",
		"schema": map[string]any{
			"type": "object",
			"properties": map[string]any{
				"price":   map[string]any{"type": "number"},
				"channel": map[string]any{"type": "string"},
				"note":    map[string]any{"type": "string"},
			},
			"required": []string{"price", "channel", "note"},
		},
	}

	var lastErr error
	for _, useSearch := range attempts {
		prompt := buildPriceCheckPrompt(subject, req.Category, platform, req.CurrentPrice, pageSnippet, useSearch)
		for _, modelName := range candidates {
			payload := map[string]any{
				"model": modelName,
				"store": false,
				"input": []map[string]any{
					{"type": "text", "text": prompt},
				},
				"response_format": schema,
			}
			timeout := 18 * time.Second
			if useSearch {
				payload["tools"] = []map[string]any{{"type": "google_search"}}
				timeout = 26 * time.Second
			}

			attemptCtx, cancel := context.WithTimeout(ctx, timeout)
			resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
			cancel()
			if err != nil {
				log.Printf("[ai] price-check %s search=%v failed: %v", modelName, useSearch, err)
				lastErr = err
				continue
			}

			text := extractOutputText(resp)
			if text == "" {
				lastErr = fmt.Errorf("%s: empty price check response", modelName)
				continue
			}

			price, channel, note := parsePriceCheckJSON(text)
			if !isPlausibleAutoPrice(price, req.CurrentPrice) {
				lastErr = fmt.Errorf("未检索到合理参考价")
				continue
			}

			price = roundPrice(price)
			if !useSearch {
				if note == "" {
					note = "页面文本提取"
				}
				return WishPriceCheckResult{
					Price:       price,
					Source:      "direct",
					Status:      "ok",
					Note:        note,
					Platform:    platform,
					VisionModel: modelName,
					Message:     fmt.Sprintf("已从页面内容提取最新价格 ¥%.0f", price),
					CheckedAt:   checkedAt,
				}
			}

			status := "ai_fallback"
			if sourceURL == "" {
				status = "ok"
			}
			labelNote := "AI 联网参考价"
			if meta.Blocked {
				labelNote = "页面受限，AI 联网参考价"
			}
			if channel != "" {
				labelNote = labelNote + " · " + channel
			} else if note != "" {
				labelNote = labelNote + " · " + note
			}
			msg := fmt.Sprintf("已通过 AI 联网检索参考价 ¥%.0f", price)
			if meta.Blocked {
				plat := platform
				if plat == "" {
					plat = "商品"
				}
				msg = fmt.Sprintf("%s页面受限，已降级为 AI 联网参考价 ¥%.0f", plat, price)
			} else if sourceURL != "" {
				msg = fmt.Sprintf("原链接未公开明确售价，已降级为 AI 联网参考价 ¥%.0f", price)
			}
			return WishPriceCheckResult{
				Price:       price,
				Source:      "ai",
				Status:      status,
				Note:        labelNote,
				Platform:    platform,
				Blocked:     meta.Blocked,
				VisionModel: modelName,
				Message:     msg,
				CheckedAt:   checkedAt,
			}
		}
	}

	finalStatus := "error"
	if meta.Blocked {
		finalStatus = "blocked"
	}
	msg := friendlyAIError(lastErr)
	if meta.Blocked {
		msg = "商品页触发登录验证且联网查价暂未成功，建议手动记一笔实价"
	}
	return WishPriceCheckResult{
		Status:    finalStatus,
		Blocked:   meta.Blocked,
		Platform:  platform,
		Message:   msg,
		CheckedAt: checkedAt,
	}
}

func buildPageSnippet(meta pageMeta) string {
	var parts []string
	if meta.Title != "" {
		parts = append(parts, "标题: "+meta.Title)
	}
	if meta.Description != "" {
		parts = append(parts, "描述: "+meta.Description)
	}
	if meta.BodyText != "" {
		parts = append(parts, "正文: "+meta.BodyText)
	}
	joined := strings.Join(parts, "\n")
	runes := []rune(joined)
	if len(runes) > 1500 {
		return string(runes[:1500])
	}
	return joined
}

func buildPriceCheckPrompt(subject, category, platform string, currentPrice float64, snippet string, useSearch bool) string {
	if !useSearch {
		return fmt.Sprintf(`请从以下商品页面公开文本中提取该商品当前的人民币真实售价，返回严格 JSON：
- price: 纯数字人民币价格（未找到明确售价时返回 0）
- channel: 平台名（如 "京东" / "淘宝" / "得物" / ""）
- note: 简短备注（不超过 18 字，如 "券后价" / "旗舰店标价"）

商品：%s
页面文本：
%s`, subject, snippet)
	}

	hint := ""
	if currentPrice > 0 {
		hint = fmt.Sprintf("\n用户上次记录价格：¥%.2f（仅作数量级参考，请以检索到的当前常见售价为准）", currentPrice)
	}
	platHint := ""
	if platform != "" {
		platHint = "\n优先参考渠道：" + platform
	}
	catHint := ""
	if category != "" {
		catHint = "\n商品分类：" + category
	}
	return fmt.Sprintf(`请使用 Google 搜索查询以下商品目前在中国大陆主流电商平台（京东、天猫、淘宝、得物、官网等）的常见全新在售参考价（人民币），返回严格 JSON：
- price: 纯数字人民币参考售价（若确实无法确定则返回 0）
- channel: 价格来源渠道简称（不超过 10 字，如 "京东自营" / "官网" / "全网均价"）
- note: 简短说明（不超过 18 字，无营销词、无 emoji）

商品名称：%s%s%s%s`, subject, catHint, platHint, hint)
}

func parsePriceCheckJSON(raw string) (price float64, channel, note string) {
	text := strings.TrimSpace(raw)
	if start := strings.IndexByte(text, '{'); start >= 0 {
		if end := strings.LastIndexByte(text, '}'); end > start {
			text = text[start : end+1]
		}
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(text), &obj); err != nil {
		return 0, "", ""
	}
	price = parsePriceValue(obj["price"])
	if v, ok := obj["channel"].(string); ok {
		channel = strings.TrimSpace(v)
	}
	if v, ok := obj["note"].(string); ok {
		note = strings.TrimSpace(v)
	}
	return price, channel, note
}

func roundPrice(v float64) float64 {
	return float64(int64(v*100+0.5)) / 100
}
