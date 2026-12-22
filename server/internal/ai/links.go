package ai

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"time"
)

type ParsedLinkResult struct {
	Name           string  `json:"name"`
	Brand          string  `json:"brand"`
	Category       string  `json:"category"`
	Price          float64 `json:"price"`
	Platform       string  `json:"platform"`
	Reason         string  `json:"reason"`
	Room           string  `json:"room,omitempty"`
	Container      string  `json:"container,omitempty"`
	SourceURL      string  `json:"sourceUrl"`
	ImageURL       string  `json:"imageUrl,omitempty"`
	StickerURL     string  `json:"stickerUrl,omitempty"`
	VisionModel    string  `json:"visionModel,omitempty"`
	ImageModelUsed string  `json:"imageModelUsed,omitempty"`
	Warning        string  `json:"warning,omitempty"`
}

var (
	reURL       = regexp.MustCompile(`https?://[^\s\x{4e00}-\x{9fff}「」【】<>"]+`)
	reTitleTag  = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reMetaTag   = regexp.MustCompile(`(?is)<meta\s+[^>]+>`)
	reAttrProp  = regexp.MustCompile(`(?i)(?:property|name)\s*=\s*["']([^"']+)["']`)
	reAttrCont  = regexp.MustCompile(`(?i)content\s*=\s*["']([^"']+)["']`)
	reSpaces    = regexp.MustCompile(`\s+`)
)

// ParseEcommerceLink parses a pasted share copy or URL from Douyin, Xianyu, JD,
// Taobao, Zhuanzhuan, etc., into structured Wishlist fields and optionally draws
// a matching hand-drawn die-cut sticker.
func (s *Service) ParseEcommerceLink(ctx context.Context, rawText string, generateSticker bool) (ParsedLinkResult, error) {
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		return ParsedLinkResult{}, ErrNotConfigured
	}

	cleanedInput := strings.TrimSpace(rawText)
	if cleanedInput == "" {
		return ParsedLinkResult{}, errors.New("分享口令或链接不能为空")
	}

	start := time.Now()
	sourceURL := extractFirstURL(cleanedInput)
	detectedPlatform := detectPlatformFromShareText(cleanedInput, sourceURL)

	// Best-effort lightweight public page metadata fetch (never bypasses login/CAPTCHA).
	metaTitle, metaDesc, metaImg := "", "", ""
	if sourceURL != "" {
		metaTitle, metaDesc, metaImg = s.fetchPublicPageMeta(ctx, sourceURL)
	}

	prompt := fmt.Sprintf(`你是一个极简个人物品管理应用「渡物」的电商商品链接解析助手。
用户从国内电商/二手平台（京东、淘宝、天猫、得物、拼多多、抖音商城、闲鱼、转转等）复制了分享口令或商品链接，请提取结构化物品信息，返回严格 JSON：
- name: 简洁准确的中文商品名（去除【百亿补贴】【7天无理由】【包邮】【现货】【官方正品】等营销词与口令乱码，保留品牌+核心型号/规格，不超过 22 字）
- brand: 品牌名（不确定或个人闲置无标写 "自选"）
- category: 必须从 ["数码", "摄影", "家居", "穿戴", "生活", "出行"] 中选最贴切的一个
- price: 人民币价格纯数字（如果原文或页面信息里有价格请严格提取；如果没有明确价格，请按该商品常见市场均价给出合理估算数字，不要返回 0 除非完全无法判断物品是什么）
- platform: 来源平台（必须从 ["京东", "淘宝", "得物", "拼多多", "抖音商城", "闲鱼", "转转", "其他"] 中选一个，初步识别为 "%s"）
- room: 推荐存放房间（如 "书房"、"客厅"、"卧室"、"玄关"、"随身"）
- container: 推荐具体位置（如 "桌面"、"防潮箱"、"衣柜"、"通勤包"、"鞋柜"）
- reason: 一句简短克制的物品备注（10-24字，如核心卖点/版本规格或成色，无营销腔，无 emoji）

用户粘贴的原文：
%s`, detectedPlatform, cleanedInput)

	if metaTitle != "" || metaDesc != "" {
		prompt += fmt.Sprintf("\n\n页面公开元信息（供辅助参考）：\n标题: %s\n描述: %s", metaTitle, metaDesc)
	}

	candidates := []string{cfg.VisionModel}
	for _, fb := range visionFallbacks {
		if fb != cfg.VisionModel {
			candidates = append(candidates, fb)
		}
	}

	var (
		parsed   ParsedLinkResult
		modelHit string
		lastErr  error
	)
	for _, modelName := range candidates {
		payload := map[string]any{
			"model": modelName,
			"store": false,
			"input": []map[string]any{
				{
					"type": "text",
					"text": prompt,
				},
			},
			"response_format": map[string]any{
				"type":      "text",
				"mime_type": "application/json",
				"schema": map[string]any{
					"type": "object",
					"properties": map[string]any{
						"name":      map[string]any{"type": "string"},
						"brand":     map[string]any{"type": "string"},
						"category":  map[string]any{"type": "string", "enum": []string{"数码", "摄影", "家居", "穿戴", "生活", "出行"}},
						"price":     map[string]any{"type": "number"},
						"platform":  map[string]any{"type": "string"},
						"room":      map[string]any{"type": "string"},
						"container": map[string]any{"type": "string"},
						"reason":    map[string]any{"type": "string"},
					},
					"required": []string{"name", "brand", "category", "price", "platform", "reason"},
				},
			},
		}

		attemptCtx, cancel := context.WithTimeout(ctx, 18*time.Second)
		resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
		cancel()
		if err != nil {
			log.Printf("[ai] parse-link %s failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}

		text := extractOutputText(resp)
		if text == "" {
			lastErr = fmt.Errorf("%s: empty link response", modelName)
			continue
		}

		res, err := parseLinkJSON(text, detectedPlatform, sourceURL)
		if err != nil {
			log.Printf("[ai] parse-link %s json failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s parse link json: %w", modelName, err)
			continue
		}
		parsed = res
		modelHit = modelName
		break
	}

	if modelHit == "" {
		return ParsedLinkResult{}, errors.New(friendlyAIError(lastErr))
	}
	parsed.VisionModel = modelHit
	if metaImg != "" {
		parsed.ImageURL = metaImg
	}

	if generateSticker && parsed.Name != "" {
		desc := strings.TrimSpace(strings.Join([]string{parsed.Brand, parsed.Name}, " "))
		if parsed.Category != "" {
			desc += " (" + parsed.Category + ")"
		}
		imgBytes, imgMime, imgModel, imgErr := s.generateHandDrawnSticker(ctx, cfg, "", "", desc)
		if imgErr == nil {
			if url, saveErr := s.saveUploadBytes(imgBytes, extFromMime(imgMime)); saveErr == nil {
				parsed.StickerURL = url
				parsed.ImageModelUsed = imgModel
			}
		} else {
			parsed.Warning = "已解析商品信息；" + friendlyAIError(imgErr)
		}
	}

	log.Printf("[ai] parse-link ok in %s vision=%s image=%s platform=%s name=%q price=%.0f",
		time.Since(start).Round(time.Millisecond), parsed.VisionModel, parsed.ImageModelUsed, parsed.Platform, parsed.Name, parsed.Price)
	return parsed, nil
}

func extractFirstURL(s string) string {
	m := reURL.FindString(s)
	return strings.TrimRight(m, ".,;!?)]}'\"")
}

func detectPlatformFromShareText(text, urlStr string) string {
	combined := strings.ToLower(text + " " + urlStr)
	switch {
	case strings.Contains(combined, "得物"), strings.Contains(combined, "poizon"), strings.Contains(combined, "dewu"), strings.Contains(combined, "dw4.co"), strings.Contains(combined, "毒app"):
		return "得物"
	case strings.Contains(combined, "闲鱼"), strings.Contains(combined, "goofish"), strings.Contains(combined, "2.taobao"):
		return "闲鱼"
	case strings.Contains(combined, "转转"), strings.Contains(combined, "zhuanzhuan"):
		return "转转"
	case strings.Contains(combined, "抖音"), strings.Contains(combined, "douyin"), strings.Contains(combined, "iesdouyin"), strings.Contains(combined, "jinritemai"), strings.Contains(combined, "抖店"):
		return "抖音商城"
	case strings.Contains(combined, "京东"), strings.Contains(combined, "jd.com"), strings.Contains(combined, "3.cn"), strings.Contains(combined, "jingdong"):
		return "京东"
	case strings.Contains(combined, "淘宝"), strings.Contains(combined, "天猫"), strings.Contains(combined, "taobao"), strings.Contains(combined, "tmall"), strings.Contains(combined, "tb.cn"), strings.Contains(combined, "淘口令"):
		return "淘宝"
	case strings.Contains(combined, "拼多多"), strings.Contains(combined, "yangkeduo"), strings.Contains(combined, "pinduoduo"), strings.Contains(combined, "pdd"):
		return "拼多多"
	default:
		return "其他"
	}
}

func (s *Service) fetchPublicPageMeta(ctx context.Context, rawURL string) (string, string, string) {
	fetchCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()

	req, err := http.NewRequestWithContext(fetchCtx, http.MethodGet, rawURL, nil)
	if err != nil {
		return "", "", ""
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return "", "", ""
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return "", "", ""
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if !strings.Contains(ct, "text/html") && !strings.Contains(ct, "application/xhtml") {
		return "", "", ""
	}

	rawBytes, err := io.ReadAll(io.LimitReader(resp.Body, 384<<10))
	if err != nil {
		return "", "", ""
	}
	doc := string(rawBytes)

	var ogTitle, ogDesc, ogImage, titleTag string
	if m := reTitleTag.FindStringSubmatch(doc); len(m) >= 2 {
		titleTag = cleanMetaText(m[1])
	}
	for _, tag := range reMetaTag.FindAllString(doc, 60) {
		pm := reAttrProp.FindStringSubmatch(tag)
		cm := reAttrCont.FindStringSubmatch(tag)
		if len(pm) < 2 || len(cm) < 2 {
			continue
		}
		key := strings.ToLower(strings.TrimSpace(pm[1]))
		val := cleanMetaText(cm[1])
		switch key {
		case "og:title":
			if ogTitle == "" {
				ogTitle = val
			}
		case "og:description", "description":
			if ogDesc == "" {
				ogDesc = val
			}
		case "og:image":
			if ogImage == "" && (strings.HasPrefix(val, "http://") || strings.HasPrefix(val, "https://")) {
				ogImage = val
			}
		}
	}

	bestTitle := ogTitle
	if bestTitle == "" {
		bestTitle = titleTag
	}
	if isBlockedMetaTitle(bestTitle) {
		return "", "", ""
	}
	if len([]rune(bestTitle)) > 120 {
		bestTitle = string([]rune(bestTitle)[:120])
	}
	if len([]rune(ogDesc)) > 200 {
		ogDesc = string([]rune(ogDesc)[:200])
	}
	return bestTitle, ogDesc, ogImage
}

func cleanMetaText(s string) string {
	s = html.UnescapeString(s)
	s = reSpaces.ReplaceAllString(strings.TrimSpace(s), " ")
	return s
}

func isBlockedMetaTitle(title string) bool {
	if title == "" {
		return true
	}
	lower := strings.ToLower(title)
	blocked := []string{
		"安全验证", "验证码", "请登录", "登录", "access denied", "captcha",
		"robot", "verify", "blocked", "403", "404", "页面不存在", "系统繁忙",
	}
	for _, kw := range blocked {
		if strings.Contains(lower, kw) {
			return true
		}
	}
	return false
}

func parseLinkJSON(raw, fallbackPlatform, sourceURL string) (ParsedLinkResult, error) {
	text := strings.TrimSpace(raw)
	if start := strings.IndexByte(text, '{'); start >= 0 {
		if end := strings.LastIndexByte(text, '}'); end > start {
			text = text[start : end+1]
		}
	}

	var obj map[string]any
	if err := json.Unmarshal([]byte(text), &obj); err != nil {
		return ParsedLinkResult{}, err
	}

	str := func(k string) string {
		if v, ok := obj[k]; ok && v != nil {
			return strings.TrimSpace(fmt.Sprint(v))
		}
		return ""
	}

	name := str("name")
	if name == "" {
		return ParsedLinkResult{}, errors.New("未识别出商品名称，请尝试复制带商品标题的完整分享口令")
	}

	price := 0.0
	if rawPrice, ok := obj["price"]; ok && rawPrice != nil {
		switch v := rawPrice.(type) {
		case float64:
			price = v
		case int:
			price = float64(v)
		case string:
			cleaned := strings.ReplaceAll(v, ",", "")
			if m := rePriceDigits.FindString(cleaned); m != "" {
				if f, err := strconv.ParseFloat(m, 64); err == nil {
					price = f
				}
			}
		}
	}

	brand := str("brand")
	if brand == "" || strings.EqualFold(brand, "unknown") || brand == "未知" || brand == "无" {
		brand = "自选"
	}

	platform := normalizePlatform(str("platform"))
	if platform == "其他" && fallbackPlatform != "其他" {
		platform = fallbackPlatform
	}

	room := str("room")
	if room == "" {
		room = "书房"
	}

	return ParsedLinkResult{
		Name:      name,
		Brand:     brand,
		Category:  normalizeCategory(str("category")),
		Price:     price,
		Platform:  platform,
		Reason:    str("reason"),
		Room:      room,
		Container: str("container"),
		SourceURL: sourceURL,
	}, nil
}
