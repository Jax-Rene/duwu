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

type pageMeta struct {
	FinalURL    string
	Title       string
	Description string
	ImageURL    string
	Brand       string
	Price       float64
}

var (
	reURL              = regexp.MustCompile(`https?://[^\s\x{4e00}-\x{9fff}「」【】<>"]+`)
	reTitleTag         = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reMetaTag          = regexp.MustCompile(`(?is)<meta\s+[^>]+>`)
	reJSONLDScript     = regexp.MustCompile(`(?is)<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>`)
	reAttrProp         = regexp.MustCompile(`(?i)(?:property|name)\s*=\s*["']([^"']+)["']`)
	reAttrCont         = regexp.MustCompile(`(?i)content\s*=\s*["']([^"']+)["']`)
	reSpaces           = regexp.MustCompile(`\s+`)
	reEmojiWrappedCode = regexp.MustCompile(`(?:\p{So}\s*)+[A-Za-z0-9]{6,24}(?:\s*\p{So})+`)
	reSymWrappedCode   = regexp.MustCompile(`[￥¥₴€$¢₳][A-Za-z0-9]{6,24}[￥¥₴€$¢₳]`)
	reDouyinPrefix     = regexp.MustCompile(`^\d+\.\d{2}\s+`)
	reTaobaoPrefix     = regexp.MustCompile(`^\d{1,2}\s*[￥¥₴]`)
	reShareVerifyCode  = regexp.MustCompile(`\b[A-Z]{2}\d{4}\b`)
	reDouyinTailSig    = regexp.MustCompile(`\b\d{2}/\d{2}\s+[A-Za-z0-9@._-]{4,}\b`)
	reBracketPlatform  = regexp.MustCompile(`(?i)【\s*(?:小红书|小红书app|淘宝|天猫|京东|得物|得物app|拼多多|闲鱼|转转|抖音|抖音商城)\s*】`)
	reShareCTAs        = []*regexp.Regexp{
		regexp.MustCompile(`(?i)点击链接(?:或者|或)?(?:复制本条信息)?(?:直接)?打开(?:查看)?`),
		regexp.MustCompile(`(?i)(?:或者|或)\s*(?:淘宝|天猫|小红书|京东|拼多多|抖音|得物|闲鱼|转转)搜索直接打开`),
		regexp.MustCompile(`(?i)(?:长按)?复制(?:本条信息|此条消息|这段描述|口令)?(?:直接)?打开(?:抖音商城|抖音|淘宝|天猫|小红书|京东|拼多多|得物|闲鱼|转转)?(?:app)?[，,。！!\s]*(?:看看|查看)?`),
		regexp.MustCompile(`(?i)打开(?:小红书|淘宝|天猫|京东|得物|拼多多|抖音|闲鱼|转转)(?:app)?(?:查看|直接打开)?`),
		regexp.MustCompile(`(?i)打开查看`),
		regexp.MustCompile(`(?i)点击查看`),
	}
	reStandaloneEmoji    = regexp.MustCompile(`\p{So}+`)
	reCurrencyPrice      = regexp.MustCompile(`[¥￥]\s*\d+(?:\.\d{1,2})?`)
	reUnitPrice          = regexp.MustCompile(`\d+(?:\.\d{1,2})?\s*(?:元|块)`)
	reKeywordPrice       = regexp.MustCompile(`(?:到手|实付|券后|现价|售价|价格|仅需|特价|秒杀)[^0-9\n]{0,8}\d+(?:\.\d{1,2})?`)
	reStandalonePriceNum = regexp.MustCompile(`(?:^|[^\p{L}\d.])\d{3,6}(?:\.\d{1,2})?(?:$|[^\p{L}\d.])`)
	reDateSlash          = regexp.MustCompile(`\b\d{2}/\d{2}\b`)

	genericMetaTitles = map[string]bool{
		"小红书":            true,
		"小红书 - 你的生活兴趣社区": true,
		"小红书 - 你的生活指南":   true,
		"淘宝":             true,
		"淘宝网":            true,
		"淘宝网 - 淘！我喜欢":    true,
		"天猫":             true,
		"天猫tmall.com":    true,
		"京东":             true,
		"京东(jd.com)":     true,
		"拼多多":            true,
		"得物":             true,
		"得物app":          true,
		"抖音":             true,
		"抖音商城":           true,
		"闲鱼":             true,
		"转转":             true,
		"商品详情":           true,
		"商品详情页":          true,
		"微店":             true,
		"亚马逊":            true,
		"amazon":         true,
	}

	platformBrandNames = map[string]bool{
		"小红书":  true,
		"淘宝":   true,
		"天猫":   true,
		"京东":   true,
		"得物":   true,
		"拼多多":  true,
		"闲鱼":   true,
		"转转":   true,
		"抖音":   true,
		"抖音商城": true,
		"微店":   true,
	}
)

// ParseEcommerceLink parses a pasted share copy or URL from Xiaohongshu, Douyin,
// Xianyu, JD, Taobao, Dewu, Pinduoduo, Zhuanzhuan, etc., into structured Wishlist
// fields and optionally draws a matching hand-drawn die-cut sticker.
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

	// Best-effort lightweight public page metadata fetch (never bypasses login/CAPTCHA).
	var meta pageMeta
	if sourceURL != "" {
		meta = s.fetchPublicPageMeta(ctx, sourceURL)
	}

	detectedPlatform := detectPlatformFromShareText(cleanedInput, strings.TrimSpace(sourceURL+" "+meta.FinalURL))
	titleHint := extractShareCopyTitleHint(cleanedInput)
	hasExplicitPrice := meta.Price > 0 || hasExplicitPriceInText(cleanedInput)
	useSearch := meta.Title == "" || !hasExplicitPrice

	prompt := fmt.Sprintf(`你是一个极简个人物品管理应用「渡物」的电商商品链接解析助手。
用户从国内电商/二手平台（京东、淘宝、天猫、小红书、得物、拼多多、抖音商城、闲鱼、转转、亚马逊等）复制了分享口令或商品链接，请提取结构化物品信息，返回严格 JSON：
- name: 简洁准确的中文商品名（去除【百亿补贴】【7天无理由】【包邮】【现货】【官方正品】等营销词、分享口令乱码、验证码、emoji 与平台引导语，保留品牌+核心型号/规格，不超过 22 字）
- brand: 品牌名（不要填平台名如"小红书"/"淘宝"，也不要把系列简称如"MVT"当品牌；不确定或个人闲置无标写 "自选"）
- category: 必须从 ["数码", "摄影", "家居", "穿戴", "生活", "出行"] 中选最贴切的一个
- price: 人民币价格纯数字（如果原文或页面信息里有明确价格请严格提取；如果没有明确价格，请按该商品中国大陆官方或常见市场均价给出合理估算数字，不要返回 0 除非完全无法判断物品是什么）
- platform: 来源平台（必须从 ["京东", "淘宝", "小红书", "得物", "拼多多", "抖音商城", "闲鱼", "转转", "亚马逊", "其他"] 中选一个，初步识别为 "%s"）
- room: 推荐存放房间（如 "书房"、"客厅"、"卧室"、"玄关"、"随身"）
- container: 推荐具体位置（如 "桌面"、"防潮箱"、"衣柜"、"通勤包"、"鞋柜"）
- reason: 一句简短克制的物品备注（10-24字，如核心卖点/版本规格或成色，无营销腔，无 emoji）

识别准则：
1. 务必剥离所有口令乱码（如 "38xkyiZe78L"、"CZ3581"）、emoji、平台名和「点击链接打开查看」等文案，不要让它们出现在 name 或 brand 中。
2. 遇到常见品牌或经典系列简称时请还原真实品牌与品名（例如："MVT运动速干长袖" -> brand 为 "lululemon"，name 为 "lululemon MVT 运动速干长袖"；"XT-6" -> "Salomon"；"GR3x" -> "Ricoh"）。当可用 Google 搜索时，请先核实商品真实品牌、官方名称、品类与中国大陆常见零售参考价（RMB）。
3. 严格映射品类与收纳位置：服饰、运动服、鞋靴、包袋、手表配饰统一归入 category "穿戴"（推荐 "卧室"/"衣柜" 或 "玄关"/"鞋柜"）；相机镜头归入 "摄影"（"书房"/"防潮箱"）。

用户粘贴的原文：
%s`, detectedPlatform, cleanedInput)

	if titleHint != "" {
		prompt += fmt.Sprintf("\n\n提取出的核心商品线索: %s", titleHint)
	}

	if meta.Title != "" || meta.Description != "" || meta.Brand != "" || meta.Price > 0 {
		var metaLines []string
		if meta.Title != "" {
			metaLines = append(metaLines, "标题: "+meta.Title)
		}
		if meta.Brand != "" {
			metaLines = append(metaLines, "品牌: "+meta.Brand)
		}
		if meta.Price > 0 {
			metaLines = append(metaLines, fmt.Sprintf("价格: %.2f", meta.Price))
		}
		if meta.Description != "" {
			metaLines = append(metaLines, "描述: "+meta.Description)
		}
		prompt += "\n\n页面公开元信息（供辅助参考）：\n" + strings.Join(metaLines, "\n")
	}

	schema := map[string]any{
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
	}

	candidates := []string{cfg.VisionModel}
	for _, fb := range visionFallbacks {
		if fb != cfg.VisionModel {
			candidates = append(candidates, fb)
		}
	}

	var (
		parsed     ParsedLinkResult
		modelHit   string
		usedSearch bool
		lastErr    error
	)
	for _, modelName := range candidates {
		attemptModes := []bool{false}
		if useSearch {
			attemptModes = []bool{true, false}
		}

		for _, withSearch := range attemptModes {
			payload := map[string]any{
				"model": modelName,
				"store": false,
				"input": []map[string]any{
					{
						"type": "text",
						"text": prompt,
					},
				},
				"response_format": schema,
			}
			timeout := 18 * time.Second
			if withSearch {
				payload["tools"] = []map[string]any{{"type": "google_search"}}
				timeout = 25 * time.Second
			}

			attemptCtx, cancel := context.WithTimeout(ctx, timeout)
			resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
			cancel()
			if err != nil {
				log.Printf("[ai] parse-link %s search=%v failed: %v", modelName, withSearch, err)
				lastErr = fmt.Errorf("%s: %w", modelName, err)
				continue
			}

			text := extractOutputText(resp)
			if text == "" {
				log.Printf("[ai] parse-link %s search=%v empty response", modelName, withSearch)
				lastErr = fmt.Errorf("%s: empty link response", modelName)
				continue
			}

			res, err := parseLinkJSON(text, detectedPlatform, sourceURL)
			if err != nil {
				log.Printf("[ai] parse-link %s search=%v json failed: %v", modelName, withSearch, err)
				lastErr = fmt.Errorf("%s parse link json: %w", modelName, err)
				continue
			}
			parsed = res
			modelHit = modelName
			usedSearch = withSearch
			break
		}
		if modelHit != "" {
			break
		}
	}

	if modelHit == "" {
		return ParsedLinkResult{}, errors.New(friendlyAIError(lastErr))
	}
	parsed.VisionModel = modelHit
	if meta.ImageURL != "" {
		parsed.ImageURL = meta.ImageURL
	}

	var warnings []string
	if generateSticker && parsed.Name != "" {
		desc := parsed.Name
		if parsed.Brand != "" && parsed.Brand != "自选" &&
			!strings.Contains(strings.ToLower(parsed.Name), strings.ToLower(parsed.Brand)) {
			desc = strings.TrimSpace(parsed.Brand + " " + parsed.Name)
		}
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
			warnings = append(warnings, "已解析商品信息；"+friendlyAIError(imgErr))
		}
	}

	if !hasExplicitPrice && parsed.Price > 0 {
		warnings = append(warnings, "原链接未公开售价，已按参考价估算，可点击微调")
	}
	if len(warnings) > 0 {
		parsed.Warning = strings.Join(warnings, "；")
	}

	log.Printf("[ai] parse-link ok in %s vision=%s search=%v image=%s platform=%s name=%q price=%.0f",
		time.Since(start).Round(time.Millisecond), parsed.VisionModel, usedSearch, parsed.ImageModelUsed, parsed.Platform, parsed.Name, parsed.Price)
	return parsed, nil
}

func extractFirstURL(s string) string {
	m := reURL.FindString(s)
	return strings.TrimRight(m, ".,;!?)]}'\"")
}

func detectPlatformFromShareText(text, urlStr string) string {
	combined := strings.ToLower(text + " " + urlStr)
	switch {
	case strings.Contains(combined, "小红书"), strings.Contains(combined, "xiaohongshu"), strings.Contains(combined, "xhslink"), strings.Contains(combined, "xhsdiscover"):
		return "小红书"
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
	case strings.Contains(combined, "亚马逊"), strings.Contains(combined, "amazon"), strings.Contains(combined, "amzn.to"):
		return "亚马逊"
	case strings.Contains(combined, "微店"), strings.Contains(combined, "weidian"), strings.Contains(combined, "youshop10"):
		return "微店"
	default:
		return "其他"
	}
}

func extractShareCopyTitleHint(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" {
		return ""
	}
	s = reURL.ReplaceAllString(s, " ")
	s = reEmojiWrappedCode.ReplaceAllString(s, " ")
	s = reSymWrappedCode.ReplaceAllString(s, " ")
	s = reDouyinPrefix.ReplaceAllString(s, "")
	s = reTaobaoPrefix.ReplaceAllString(s, "")
	s = reShareVerifyCode.ReplaceAllString(s, " ")
	s = reDouyinTailSig.ReplaceAllString(s, " ")
	s = reBracketPlatform.ReplaceAllString(s, " ")
	for _, re := range reShareCTAs {
		s = re.ReplaceAllString(s, " ")
	}
	s = reStandaloneEmoji.ReplaceAllString(s, " ")
	s = reSpaces.ReplaceAllString(s, " ")
	s = strings.TrimSpace(s)
	s = strings.Trim(s, "「」【】\"'“”‘’ ")
	return strings.TrimSpace(s)
}

func hasExplicitPriceInText(raw string) bool {
	s := strings.TrimSpace(raw)
	if s == "" {
		return false
	}
	s = reURL.ReplaceAllString(s, " ")
	s = reEmojiWrappedCode.ReplaceAllString(s, " ")
	s = reSymWrappedCode.ReplaceAllString(s, " ")
	s = reDouyinPrefix.ReplaceAllString(s, "")
	s = reTaobaoPrefix.ReplaceAllString(s, "")
	s = reShareVerifyCode.ReplaceAllString(s, " ")
	s = reDouyinTailSig.ReplaceAllString(s, " ")
	s = reDateSlash.ReplaceAllString(s, " ")

	if reCurrencyPrice.MatchString(s) || reUnitPrice.MatchString(s) || reKeywordPrice.MatchString(s) {
		return true
	}
	if strings.Contains(s, "出") && reStandalonePriceNum.MatchString(s) {
		return true
	}
	return false
}

func (s *Service) fetchPublicPageMeta(ctx context.Context, rawURL string) pageMeta {
	fetchCtx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()

	req, err := http.NewRequestWithContext(fetchCtx, http.MethodGet, rawURL, nil)
	if err != nil {
		return pageMeta{}
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return pageMeta{}
	}
	defer resp.Body.Close()

	var meta pageMeta
	if resp.Request != nil && resp.Request.URL != nil {
		meta.FinalURL = resp.Request.URL.String()
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return meta
	}
	ct := strings.ToLower(resp.Header.Get("Content-Type"))
	if !strings.Contains(ct, "text/html") && !strings.Contains(ct, "application/xhtml") {
		return meta
	}

	rawBytes, err := io.ReadAll(io.LimitReader(resp.Body, 384<<10))
	if err != nil {
		return meta
	}
	doc := string(rawBytes)

	var ogTitle, twTitle, ogDesc, twDesc, ogImage, twImage, titleTag string
	if m := reTitleTag.FindStringSubmatch(doc); len(m) >= 2 {
		titleTag = cleanMetaText(m[1])
	}
	for _, tag := range reMetaTag.FindAllString(doc, 80) {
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
		case "twitter:title":
			if twTitle == "" {
				twTitle = val
			}
		case "og:description", "description":
			if ogDesc == "" {
				ogDesc = val
			}
		case "twitter:description":
			if twDesc == "" {
				twDesc = val
			}
		case "og:image":
			if ogImage == "" && isHTTPURL(val) {
				ogImage = val
			}
		case "twitter:image":
			if twImage == "" && isHTTPURL(val) {
				twImage = val
			}
		case "og:price:amount", "product:price:amount":
			if meta.Price == 0 {
				meta.Price = parsePriceValue(val)
			}
		}
	}

	ldName, ldBrand, ldDesc, ldImage, ldPrice := extractJSONLDProduct(doc)

	for _, candidate := range []string{ldName, ogTitle, twTitle, titleTag} {
		if cleaned := cleanAndFilterMetaTitle(candidate); cleaned != "" {
			meta.Title = cleaned
			break
		}
	}
	for _, candidate := range []string{ldDesc, ogDesc, twDesc} {
		if candidate != "" {
			meta.Description = candidate
			break
		}
	}
	if meta.Title == "" && isGenericMetaDescription(meta.Description) {
		meta.Description = ""
	}
	if len([]rune(meta.Description)) > 200 {
		meta.Description = string([]rune(meta.Description)[:200])
	}

	for _, candidate := range []string{ldImage, ogImage, twImage} {
		if isHTTPURL(candidate) {
			meta.ImageURL = candidate
			break
		}
	}
	meta.Brand = ldBrand
	if meta.Price == 0 && ldPrice > 0 {
		meta.Price = ldPrice
	}

	return meta
}

func extractJSONLDProduct(doc string) (name, brand, desc, image string, price float64) {
	matches := reJSONLDScript.FindAllStringSubmatch(doc, 10)
	for _, m := range matches {
		if len(m) < 2 {
			continue
		}
		raw := strings.TrimSpace(html.UnescapeString(m[1]))
		if raw == "" {
			continue
		}
		var decoded any
		if err := json.Unmarshal([]byte(raw), &decoded); err != nil {
			continue
		}
		if prod := findJSONLDProductNode(decoded); prod != nil {
			if v, ok := prod["name"].(string); ok && name == "" {
				name = cleanMetaText(v)
			}
			if desc == "" {
				if v, ok := prod["description"].(string); ok {
					desc = cleanMetaText(v)
				}
			}
			if brand == "" {
				switch b := prod["brand"].(type) {
				case string:
					brand = cleanMetaText(b)
				case map[string]any:
					if bn, ok := b["name"].(string); ok {
						brand = cleanMetaText(bn)
					}
				}
			}
			if image == "" {
				image = extractJSONLDImage(prod["image"])
			}
			if price == 0 {
				price = extractJSONLDPrice(prod["offers"])
			}
			return name, brand, desc, image, price
		}
	}
	return "", "", "", "", 0
}

func findJSONLDProductNode(node any) map[string]any {
	switch v := node.(type) {
	case map[string]any:
		if isJSONLDProductType(v["@type"]) {
			return v
		}
		if graph, ok := v["@graph"]; ok {
			if found := findJSONLDProductNode(graph); found != nil {
				return found
			}
		}
	case []any:
		for _, item := range v {
			if found := findJSONLDProductNode(item); found != nil {
				return found
			}
		}
	}
	return nil
}

func isJSONLDProductType(t any) bool {
	switch v := t.(type) {
	case string:
		return strings.EqualFold(strings.TrimSpace(v), "Product")
	case []any:
		for _, item := range v {
			if s, ok := item.(string); ok && strings.EqualFold(strings.TrimSpace(s), "Product") {
				return true
			}
		}
	}
	return false
}

func extractJSONLDImage(img any) string {
	switch v := img.(type) {
	case string:
		if isHTTPURL(strings.TrimSpace(v)) {
			return strings.TrimSpace(v)
		}
	case []any:
		for _, item := range v {
			if u := extractJSONLDImage(item); u != "" {
				return u
			}
		}
	case map[string]any:
		if u, ok := v["url"].(string); ok && isHTTPURL(strings.TrimSpace(u)) {
			return strings.TrimSpace(u)
		}
	}
	return ""
}

func extractJSONLDPrice(offers any) float64 {
	switch v := offers.(type) {
	case map[string]any:
		if p := parsePriceValue(v["price"]); p > 0 {
			return p
		}
		if p := parsePriceValue(v["lowPrice"]); p > 0 {
			return p
		}
	case []any:
		if len(v) > 0 {
			return extractJSONLDPrice(v[0])
		}
	}
	return 0
}

func parsePriceValue(raw any) float64 {
	if raw == nil {
		return 0
	}
	switch v := raw.(type) {
	case float64:
		if v > 0 {
			return v
		}
	case int:
		if v > 0 {
			return float64(v)
		}
	case string:
		cleaned := strings.ReplaceAll(v, ",", "")
		if m := rePriceDigits.FindString(cleaned); m != "" {
			if f, err := strconv.ParseFloat(m, 64); err == nil && f > 0 {
				return f
			}
		}
	}
	return 0
}

func isHTTPURL(s string) bool {
	return strings.HasPrefix(s, "http://") || strings.HasPrefix(s, "https://")
}

func cleanMetaText(s string) string {
	s = html.UnescapeString(s)
	s = reSpaces.ReplaceAllString(strings.TrimSpace(s), " ")
	return s
}

func cleanAndFilterMetaTitle(title string) string {
	cleaned := cleanMetaText(title)
	if cleaned == "" || isBlockedMetaTitle(cleaned) {
		return ""
	}
	if genericMetaTitles[strings.ToLower(cleaned)] {
		return ""
	}
	if len([]rune(cleaned)) > 120 {
		cleaned = string([]rune(cleaned)[:120])
	}
	return cleaned
}

func isGenericMetaDescription(desc string) bool {
	d := strings.TrimSpace(desc)
	if d == "" {
		return true
	}
	if strings.Contains(d, "你的生活兴趣社区") || strings.Contains(d, "你的生活指南") {
		return true
	}
	return genericMetaTitles[strings.ToLower(d)]
}

func isBlockedMetaTitle(title string) bool {
	if title == "" {
		return true
	}
	lower := strings.ToLower(title)
	blocked := []string{
		"安全验证", "验证码", "人机验证", "滑块验证", "请登录", "登录", "access denied", "captcha",
		"robot", "verify", "blocked", "访问受限", "跳转中", "正在跳转", "403", "404", "页面不存在", "系统繁忙",
	}
	for _, kw := range blocked {
		if strings.Contains(lower, kw) {
			return true
		}
	}
	return false
}

func defaultRoomForCategory(category string) (room, container string) {
	switch category {
	case "穿戴":
		return "卧室", "衣柜"
	case "摄影":
		return "书房", "防潮箱"
	case "家居":
		return "客厅", ""
	case "出行":
		return "玄关", ""
	default:
		return "书房", ""
	}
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

	price := parsePriceValue(obj["price"])

	brand := str("brand")
	if brand == "" || strings.EqualFold(brand, "unknown") || brand == "未知" || brand == "无" || platformBrandNames[brand] {
		brand = "自选"
	}

	category := normalizeCategory(str("category"))

	platform := normalizePlatform(str("platform"))
	if platform == "其他" && fallbackPlatform != "其他" {
		platform = fallbackPlatform
	}

	room := str("room")
	container := str("container")
	if room == "" {
		defRoom, defContainer := defaultRoomForCategory(category)
		room = defRoom
		if container == "" {
			container = defContainer
		}
	}

	return ParsedLinkResult{
		Name:      name,
		Brand:     brand,
		Category:  category,
		Price:     price,
		Platform:  platform,
		Reason:    str("reason"),
		Room:      room,
		Container: container,
		SourceURL: sourceURL,
	}, nil
}
