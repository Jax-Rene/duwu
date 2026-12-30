package ai

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"io"
	"log"
	"math"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// LinkPageContext carries public rendered content & product images extracted
// from the client's in-app WebView (for CSR e-commerce pages such as Xiaohongshu
// goods-detail where raw HTTP GET only receives an empty JS shell).
type LinkPageContext struct {
	FinalURL  string   `json:"finalUrl,omitempty"`
	Title     string   `json:"title,omitempty"`
	PageText  string   `json:"pageText,omitempty"`
	ImageURLs []string `json:"imageUrls,omitempty"`
	Blocked   bool     `json:"blocked,omitempty"`
}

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
	ContentFetched bool    `json:"contentFetched"`
	ImageFetched   bool    `json:"imageFetched"`
	VisionModel    string  `json:"visionModel,omitempty"`
	ImageModelUsed string  `json:"imageModelUsed,omitempty"`
	Warning        string  `json:"warning,omitempty"`
}

type pageMeta struct {
	FinalURL    string
	Title       string
	Description string
	BodyText    string
	ImageURL    string
	ImageURLs   []string
	Brand       string
	Price       float64
	Blocked     bool
}

type downloadedImage struct {
	SourceURL string
	Bytes     []byte
	MimeType  string
}

var (
	reURL              = regexp.MustCompile(`https?://[^\s\x{4e00}-\x{9fff}「」【】<>"]+`)
	reTitleTag         = regexp.MustCompile(`(?is)<title[^>]*>(.*?)</title>`)
	reMetaTag          = regexp.MustCompile(`(?is)<meta\s+[^>]+>`)
	reJSONLDScript     = regexp.MustCompile(`(?is)<script[^>]+type\s*=\s*["']application/ld\+json["'][^>]*>(.*?)</script>`)
	reInitialState     = regexp.MustCompile(`(?is)window\.__INITIAL_STATE__\s*=\s*(\{.*?\})\s*(?:;|</script>)`)
	reNextDataScript   = regexp.MustCompile(`(?is)<script[^>]+id\s*=\s*["']__NEXT_DATA__["'][^>]*>(.*?)</script>`)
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
	reCurrencyPrice      = regexp.MustCompile(`[¥￥]\s*(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?`)
	reUnitPrice          = regexp.MustCompile(`(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?\s*(?:元|块)`)
	reKeywordPrice       = regexp.MustCompile(`(?:到手|实付|券后|现价|售价|价格|京东价|仅需|特价|秒杀)[^0-9\n]{0,8}(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?`)
	reJDPrice            = regexp.MustCompile(`"jdPrice"\s*:\s*"((?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d{1,2})?)"`)
	reStandalonePriceNum = regexp.MustCompile(`(?:^|[^\p{L}\d.])\d{3,6}(?:\.\d{1,2})?(?:$|[^\p{L}\d.])`)
	reDateSlash          = regexp.MustCompile(`\b\d{2}/\d{2}\b`)

	priceNoiseKeywords = []string{
		"红包", "领券", "优惠券", "神券", "券包", "满", "立减", "满减",
		"省钱卡", "运费", "邮费", "免息", "/期", "月供", "分期",
		"首单", "定金", "补贴", "立省", "返现", "抵扣", "立返",
		"新人", "每期", "会员",
	}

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

// ParseEcommerceLink parses a pasted share copy or URL without extra client WebView context.
func (s *Service) ParseEcommerceLink(ctx context.Context, rawText string, generateSticker bool) (ParsedLinkResult, error) {
	return s.ParseEcommerceLinkWithContext(ctx, rawText, generateSticker, nil)
}

// ParseEcommerceLinkWithContext parses a pasted share copy or URL from Xiaohongshu,
// Douyin, Xianyu, JD, Taobao, Dewu, Pinduoduo, Zhuanzhuan, etc., merging optional
// client-rendered page context with server-fetched public page metadata, downloading
// real product images for multimodal Gemini Vision understanding, and drawing a
// faithful hand-drawn die-cut sticker directly from the product photo when available.
func (s *Service) ParseEcommerceLinkWithContext(
	ctx context.Context,
	rawText string,
	generateSticker bool,
	pageCtx *LinkPageContext,
) (ParsedLinkResult, error) {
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

	// 1. Gather public page metadata: merge client WebView snapshot (if provided)
	// with lightweight server-side HTTP fetch (never bypassing login/CAPTCHA).
	var meta pageMeta
	clientProvidedUseful := false
	clientBlocked := false
	if pageCtx != nil {
		clientBlocked = pageCtx.Blocked
		meta = mergeClientPageContext(meta, pageCtx)
		if meta.Title != "" || len([]rune(meta.BodyText)) >= 30 || len(meta.ImageURLs) > 0 {
			clientProvidedUseful = true
		}
	}
	if sourceURL != "" && !clientBlocked && (!clientProvidedUseful || len(meta.ImageURLs) == 0 || meta.Price == 0) {
		serverMeta := s.fetchPublicPageMeta(ctx, sourceURL)
		meta = mergePageMeta(meta, serverMeta)
	}

	// 2. Download real product photo(s) from extracted image URLs so Gemini Vision
	// and Nano Banana sticker generation can inspect the actual item.
	refererURL := meta.FinalURL
	if refererURL == "" {
		refererURL = sourceURL
	}
	downloadedImgs := s.downloadProductImages(ctx, meta.ImageURLs, refererURL, 2)

	var savedProductImgURL string
	if len(downloadedImgs) > 0 {
		primary := downloadedImgs[0]
		if saved, err := s.saveUploadBytes(primary.Bytes, extFromMime(primary.MimeType)); err == nil {
			savedProductImgURL = saved
		}
	}

	contentFetched := meta.Title != "" || meta.Description != "" || len([]rune(meta.BodyText)) >= 24 || meta.Price > 0
	imageFetched := len(downloadedImgs) > 0

	detectedPlatform := detectPlatformFromShareText(cleanedInput, strings.TrimSpace(sourceURL+" "+meta.FinalURL))
	titleHint := extractShareCopyTitleHint(cleanedInput)
	hasExplicitPrice := meta.Price > 0 || hasExplicitPriceInText(cleanedInput) || hasExplicitPriceInText(meta.BodyText)
	// Use Google Search grounding when page content or explicit price could not be read from the page.
	useSearch := !contentFetched || !hasExplicitPrice

	prompt := fmt.Sprintf(`你是一个极简个人物品管理应用「渡物」的电商商品链接与图文深度解析助手。
用户从国内电商/内容平台（小红书、京东、淘宝、天猫、得物、拼多多、抖音商城、闲鱼、转转、亚马逊等）分享了一条商品链接或口令。请结合用户原文、抓取到的页面正文详情、以及附带的商品实拍图（如有），深度理解真实商品信息并返回严格 JSON：
- name: 简洁准确的中文商品名（去除【百亿补贴】【7天无理由】【包邮】【现货】【官方正品】等营销词、分享口令乱码、验证码、emoji 与平台引导语，保留品牌+核心型号/款型/颜色或关键规格，不超过 24 字）
- brand: 品牌名（不要填平台名如"小红书"/"淘宝"，也不要把系列简称如"MVT"当品牌；不确定或个人闲置无标写 "自选"）
- category: 必须从 ["数码", "摄影", "家居", "穿戴", "生活", "出行"] 中选最贴切的一个
- price: 人民币价格纯数字（如果页面正文/元信息/原文中有明确标价或券后价请严格提取真实售价；若无明确价格再按同款商品中国大陆常见市场价合理估算）
- platform: 来源平台（必须从 ["京东", "淘宝", "小红书", "得物", "拼多多", "抖音商城", "闲鱼", "转转", "亚马逊", "其他"] 中选一个，初步识别为 "%s"）
- room: 推荐存放房间（如 "书房"、"客厅"、"卧室"、"玄关"、"随身"）
- container: 推荐具体位置（如 "桌面"、"防潮箱"、"衣柜"、"通勤包"、"鞋柜"）
- reason: 一句精炼克制的物品备注（14-36字，提炼页面正文与图片中的真实材质/配色/尺码规格/核心卖点或成色，无营销腔，无 emoji）

识别准则：
1. 若附带了商品实拍图或页面详细正文，请以图片与页面实际内容为准：仔细观察图片中的真实颜色、版型、材质、配件与品牌标志，并读取页面中的真实标价、规格与卖点，不要凭空臆造。
2. 务必剥离所有口令乱码（如 "38xkyiZe78L"、"CZ3581"）、emoji、平台名和「点击链接打开查看」等文案，不要让它们出现在 name 或 brand 中。
3. 遇到常见品牌或经典系列简称时请还原真实品牌与品名（例如："MVT运动速干长袖" -> brand 为 "lululemon"，name 为 "lululemon MVT 运动速干长袖"；"XT-6" -> "Salomon"；"GR3x" -> "Ricoh"）。当可用 Google 搜索且页面缺少明确信息时，请核实真实品牌、官方名称与大陆参考价。
4. 严格映射品类与收纳位置：服饰、运动服、鞋靴、包袋、手表配饰统一归入 category "穿戴"（推荐 "卧室"/"衣柜" 或 "玄关"/"鞋柜"）；相机镜头归入 "摄影"（"书房"/"防潮箱"）。

用户粘贴的原文：
%s`, detectedPlatform, cleanedInput)

	if titleHint != "" {
		prompt += fmt.Sprintf("\n\n提取出的核心商品线索: %s", titleHint)
	}

	if contentFetched {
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
		if meta.BodyText != "" {
			metaLines = append(metaLines, "页面渲染正文与规格详情:\n"+meta.BodyText)
		}
		prompt += "\n\n页面抓取到的真实商品信息（请优先以此为准）：\n" + strings.Join(metaLines, "\n")
	}

	if imageFetched {
		prompt += fmt.Sprintf("\n\n已一并附上从商品页抓取到的 %d 张真实商品图片，请结合图片中的真实外观、配色、版型、材质与标牌做精准识别。", len(downloadedImgs))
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

	// Build multimodal input: downloaded product images first, followed by detailed prompt text.
	inputParts := make([]map[string]any, 0, len(downloadedImgs)+1)
	for _, img := range downloadedImgs {
		inputParts = append(inputParts, map[string]any{
			"type":      "image",
			"mime_type": img.MimeType,
			"data":      base64.StdEncoding.EncodeToString(img.Bytes),
		})
	}
	inputParts = append(inputParts, map[string]any{
		"type": "text",
		"text": prompt,
	})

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
				"model":           modelName,
				"store":           false,
				"input":           inputParts,
				"response_format": schema,
			}
			timeout := 22 * time.Second
			if withSearch {
				payload["tools"] = []map[string]any{{"type": "google_search"}}
				timeout = 28 * time.Second
			}

			attemptCtx, cancel := context.WithTimeout(ctx, timeout)
			resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
			cancel()
			if err != nil {
				log.Printf("[ai] parse-link %s search=%v imgs=%d failed: %v", modelName, withSearch, len(downloadedImgs), err)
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
	parsed.ContentFetched = contentFetched
	parsed.ImageFetched = imageFetched
	if savedProductImgURL != "" {
		parsed.ImageURL = savedProductImgURL
	} else if meta.ImageURL != "" {
		parsed.ImageURL = meta.ImageURL
	}

	// 3. Sticker generation: prefer REAL photo-to-sticker when we captured a product photo,
	// with automatic text-to-sticker rescue if photo-to-sticker fails.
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
		if parsed.Reason != "" {
			desc += " - " + parsed.Reason
		}

		var (
			imgBytes []byte
			imgMime  string
			imgModel string
			imgErr   error
		)
		if len(downloadedImgs) > 0 {
			primary := downloadedImgs[0]
			primaryB64 := base64.StdEncoding.EncodeToString(primary.Bytes)
			imgBytes, imgMime, imgModel, imgErr = s.generateHandDrawnSticker(ctx, cfg, primaryB64, primary.MimeType, "")
			if imgErr != nil && !isFreeTierZeroError(imgErr) {
				log.Printf("[ai] parse-link photo-to-sticker failed (%v), falling back to text-to-sticker for %q", imgErr, parsed.Name)
				imgBytes, imgMime, imgModel, imgErr = s.generateHandDrawnSticker(ctx, cfg, "", "", desc)
			}
		} else {
			imgBytes, imgMime, imgModel, imgErr = s.generateHandDrawnSticker(ctx, cfg, "", "", desc)
		}

		if imgErr == nil {
			if url, saveErr := s.saveUploadBytes(imgBytes, extFromMime(imgMime)); saveErr == nil {
				parsed.StickerURL = url
				parsed.ImageModelUsed = imgModel
			}
		} else {
			warnings = append(warnings, "已解析商品信息；"+friendlyAIError(imgErr))
		}
	}

	// Transparently inform the user whether real page content/images were read vs fallback estimation.
	if sourceURL != "" {
		if !contentFetched && !imageFetched {
			if clientBlocked || meta.Blocked {
				warnings = append(warnings, fmt.Sprintf("%s页面需登录或触发访问验证，未抓到正文与实拍图，当前按标题估算；建议直接截图商品页用「相册图片识别」最准确", detectedPlatform))
			} else {
				warnings = append(warnings, fmt.Sprintf("原链接未公开商品正文与实拍图，当前按分享标题与检索估算；如需精准外观与售价，建议截图后用「相册图片识别」"))
			}
		} else if !imageFetched {
			warnings = append(warnings, "已读取页面内容，但未抓到可用实拍图，贴纸已按商品信息绘制")
		} else if !hasExplicitPrice && parsed.Price > 0 {
			warnings = append(warnings, "原链接未公开售价，已按参考价估算，可点击微调")
		}
	} else if !hasExplicitPrice && parsed.Price > 0 {
		warnings = append(warnings, "分享文案未包含明确售价，已按参考价估算，可点击微调")
	}

	if len(warnings) > 0 {
		parsed.Warning = strings.Join(warnings, "；")
	}

	log.Printf("[ai] parse-link ok in %s vision=%s search=%v content=%v imgs=%d imageModel=%s platform=%s name=%q price=%.0f",
		time.Since(start).Round(time.Millisecond), parsed.VisionModel, usedSearch, contentFetched, len(downloadedImgs), parsed.ImageModelUsed, parsed.Platform, parsed.Name, parsed.Price)
	return parsed, nil
}

func mergeClientPageContext(base pageMeta, c *LinkPageContext) pageMeta {
	if c == nil {
		return base
	}
	if u := strings.TrimSpace(c.FinalURL); isHTTPURL(u) {
		base.FinalURL = u
	}
	if c.Blocked || strings.Contains(strings.ToLower(base.FinalURL), "risk_handler") {
		base.Blocked = true
		return base
	}
	if t := cleanAndFilterMetaTitle(c.Title); t != "" {
		base.Title = t
	}
	if body := cleanPageBodyText(c.PageText, 2400); body != "" && !isBlockedPageBody(body) {
		base.BodyText = body
		if base.Price == 0 {
			base.Price = extractPriceFromBodyText(body)
		}
	} else if isBlockedPageBody(c.PageText) {
		base.Blocked = true
	}
	for _, raw := range c.ImageURLs {
		if norm := normalizeImageURL(raw, base.FinalURL); norm != "" && isLikelyProductImageURL(norm) {
			base.ImageURLs = appendUniqueURL(base.ImageURLs, norm)
		}
	}
	if base.ImageURL == "" && len(base.ImageURLs) > 0 {
		base.ImageURL = base.ImageURLs[0]
	}
	return base
}

func mergePageMeta(primary, secondary pageMeta) pageMeta {
	out := primary
	if out.FinalURL == "" {
		out.FinalURL = secondary.FinalURL
	}
	if out.Title == "" {
		out.Title = secondary.Title
	}
	if out.Brand == "" {
		out.Brand = secondary.Brand
	}
	if out.Description == "" {
		out.Description = secondary.Description
	}
	if out.BodyText == "" {
		out.BodyText = secondary.BodyText
	} else if secondary.BodyText != "" && !strings.Contains(out.BodyText, secondary.BodyText) && len([]rune(out.BodyText)) < 400 {
		out.BodyText = cleanPageBodyText(out.BodyText+"\n"+secondary.BodyText, 2400)
	}
	if out.Price == 0 && secondary.Price > 0 {
		out.Price = secondary.Price
	}
	for _, u := range secondary.ImageURLs {
		out.ImageURLs = appendUniqueURL(out.ImageURLs, u)
	}
	if secondary.ImageURL != "" {
		out.ImageURLs = appendUniqueURL(out.ImageURLs, secondary.ImageURL)
	}
	if out.ImageURL == "" && len(out.ImageURLs) > 0 {
		out.ImageURL = out.ImageURLs[0]
	}
	if !out.Blocked {
		out.Blocked = secondary.Blocked
	}
	return out
}

func appendUniqueURL(list []string, u string) []string {
	u = strings.TrimSpace(u)
	if u == "" {
		return list
	}
	for _, existing := range list {
		if existing == u {
			return list
		}
	}
	return append(list, u)
}

func normalizeImageURL(raw, baseURL string) string {
	s := strings.TrimSpace(html.UnescapeString(raw))
	if s == "" || strings.HasPrefix(strings.ToLower(s), "data:") {
		return ""
	}
	s = strings.ReplaceAll(s, `\u002F`, "/")
	s = strings.ReplaceAll(s, `\/`, "/")
	if strings.HasPrefix(s, "//") {
		s = "https:" + s
	}
	if !isHTTPURL(s) && baseURL != "" {
		if bu, err := url.Parse(baseURL); err == nil {
			if rel, err := url.Parse(s); err == nil {
				s = bu.ResolveReference(rel).String()
			}
		}
	}
	if !isHTTPURL(s) {
		return ""
	}
	return s
}

func isLikelyProductImageURL(u string) bool {
	lower := strings.ToLower(u)
	if !isHTTPURL(lower) {
		return false
	}
	skipSubstrings := []string{
		"favicon", "apple-touch-icon", "sprite", "qrcode", "qr_code",
		"avatar", "/logo", "logo.", "icon_", "badge", "placeholder",
		"blank.gif", "1x1", ".svg", ".ico", "loading.", "captcha",
		"epldktpk4k", "tracker", "beacon",
	}
	for _, bad := range skipSubstrings {
		if strings.Contains(lower, bad) {
			return false
		}
	}
	return true
}

func (s *Service) downloadProductImages(ctx context.Context, urls []string, referer string, maxImages int) []downloadedImage {
	if len(urls) == 0 || maxImages <= 0 {
		return nil
	}
	if maxImages > maxImageDownloadAttempts {
		maxImages = maxImageDownloadAttempts
	}
	client := s.publicHTTPClient()
	out := make([]downloadedImage, 0, maxImages)
	seen := make(map[string]bool)
	attempts := 0

	for _, raw := range urls {
		if len(out) >= maxImages || attempts >= maxImageDownloadAttempts {
			break
		}
		u := normalizeImageURL(raw, referer)
		if u == "" || seen[u] || !isLikelyProductImageURL(u) {
			continue
		}
		seen[u] = true
		attempts++

		dlCtx, cancel := context.WithTimeout(ctx, publicFetchTimeout)
		req, err := http.NewRequestWithContext(dlCtx, http.MethodGet, u, nil)
		if err != nil {
			cancel()
			continue
		}
		req.Header.Set("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1")
		req.Header.Set("Accept", "image/avif,image/webp,image/jpeg,image/png,image/*;q=0.8,*/*;q=0.5")
		if safeRef := sanitizeRefererForTarget(referer, req.URL); safeRef != "" {
			req.Header.Set("Referer", safeRef)
		}

		resp, err := client.Do(req)
		if err != nil {
			logBlockedOutbound("image", u, err)
			cancel()
			continue
		}
		data, ok := readBoundedImageBody(resp)
		resp.Body.Close()
		cancel()

		if !ok {
			continue
		}
		mime := http.DetectContentType(data)
		if !strings.HasPrefix(mime, "image/") {
			ct := strings.ToLower(strings.Split(resp.Header.Get("Content-Type"), ";")[0])
			if strings.HasPrefix(ct, "image/") {
				mime = ct
			} else {
				continue
			}
		}
		if strings.Contains(mime, "svg") || strings.Contains(mime, "icon") {
			continue
		}
		out = append(out, downloadedImage{
			SourceURL: u,
			Bytes:     data,
			MimeType:  mime,
		})
	}
	return out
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

type priceCandidate struct {
	price   float64
	keyword bool
}

func sameLineContext(body string, start, end int) string {
	lineStart := strings.LastIndexByte(body[:start], '\n') + 1
	lineEnd := len(body)
	if idx := strings.IndexByte(body[end:], '\n'); idx >= 0 {
		lineEnd = end + idx
	}
	left := body[lineStart:start]
	right := body[end:lineEnd]
	leftRunes := []rune(left)
	if len(leftRunes) > 24 {
		left = string(leftRunes[len(leftRunes)-24:])
	}
	rightRunes := []rune(right)
	if len(rightRunes) > 24 {
		right = string(rightRunes[:24])
	}
	return left + body[start:end] + right
}

func isNoisyPriceContext(ctx string) bool {
	lower := strings.ToLower(ctx)
	for _, kw := range priceNoiseKeywords {
		if strings.Contains(lower, kw) {
			return true
		}
	}
	return false
}

func extractPriceFromBodyText(body string) float64 {
	return extractPriceFromBodyTextWithHint(body, 0)
}

func extractPriceFromBodyTextWithHint(body string, hintPrice float64) float64 {
	candidates := make([]priceCandidate, 0, 8)
	collect := func(re *regexp.Regexp, isKeyword bool) {
		for _, span := range re.FindAllStringIndex(body, 25) {
			start, end := span[0], span[1]
			ctx := sameLineContext(body, start, end)
			if isNoisyPriceContext(ctx) {
				continue
			}
			raw := body[start:end]
			p := parsePriceValue(raw)
			if p <= 0 || p >= 500000 {
				continue
			}
			candidates = append(candidates, priceCandidate{price: p, keyword: isKeyword})
		}
	}
	collect(reKeywordPrice, true)
	collect(reCurrencyPrice, false)

	if len(candidates) == 0 {
		return 0
	}

	if hintPrice >= 50 {
		var bestKw, bestAny *priceCandidate
		for i := range candidates {
			cand := &candidates[i]
			if cand.price < 10 {
				continue
			}
			if cand.price < hintPrice*0.2 || cand.price > hintPrice*5.0 {
				continue
			}
			if cand.keyword {
				if bestKw == nil || math.Abs(cand.price-hintPrice) < math.Abs(bestKw.price-hintPrice) {
					bestKw = cand
				}
			} else {
				if bestAny == nil || math.Abs(cand.price-hintPrice) < math.Abs(bestAny.price-hintPrice) {
					bestAny = cand
				}
			}
		}
		if bestKw != nil {
			return bestKw.price
		}
		if bestAny != nil {
			return bestAny.price
		}
		return 0
	}

	return candidates[0].price
}

func cleanPageBodyText(raw string, maxRunes int) string {
	if strings.TrimSpace(raw) == "" {
		return ""
	}
	lines := strings.Split(strings.ReplaceAll(raw, "\r\n", "\n"), "\n")
	seen := make(map[string]bool)
	kept := make([]string, 0, len(lines))
	for _, line := range lines {
		l := reSpaces.ReplaceAllString(strings.TrimSpace(html.UnescapeString(line)), " ")
		if l == "" || seen[l] {
			continue
		}
		seen[l] = true
		kept = append(kept, l)
	}
	joined := strings.Join(kept, "\n")
	runes := []rune(joined)
	if len(runes) > maxRunes {
		joined = string(runes[:maxRunes])
	}
	return strings.TrimSpace(joined)
}

func isBlockedPageBody(text string) bool {
	t := strings.TrimSpace(text)
	if t == "" {
		return false
	}
	lower := strings.ToLower(t)
	runes := len([]rune(t))
	// Only classify as blocked if the page is short/thin AND dominated by login/CAPTCHA copy.
	if runes > 500 && hasExplicitPriceInText(t) {
		return false
	}
	gateSignals := []string{
		"拖动下方滑块", "人机验证", "安全验证", "请完成验证", "扫码登录", "请先登录",
		"登录后查看", "访问受限", "verify you are human", "captcha", "access denied",
		"京东验证", "jdr_shields", "risk_handler",
	}
	for _, sig := range gateSignals {
		if strings.Contains(lower, sig) {
			return true
		}
	}
	return false
}

func (s *Service) fetchPublicPageMeta(ctx context.Context, rawURL string) pageMeta {
	fetchCtx, cancel := context.WithTimeout(ctx, publicFetchTimeout)
	defer cancel()

	req, err := http.NewRequestWithContext(fetchCtx, http.MethodGet, rawURL, nil)
	if err != nil {
		return pageMeta{}
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 17_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.6 Mobile/15E148 Safari/604.1")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")

	resp, err := s.publicHTTPClient().Do(req)
	if err != nil {
		logBlockedOutbound("page", rawURL, err)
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

	rawBytes, err := io.ReadAll(io.LimitReader(resp.Body, 768<<10))
	if err != nil {
		return meta
	}
	doc := string(rawBytes)

	var ogTitle, twTitle, ogDesc, twDesc, titleTag string
	var metaImages []string
	if m := reTitleTag.FindStringSubmatch(doc); len(m) >= 2 {
		titleTag = cleanMetaText(m[1])
		if isBlockedMetaTitle(titleTag) {
			meta.Blocked = true
			return meta
		}
	}
	for _, tag := range reMetaTag.FindAllString(doc, 100) {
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
		case "og:image", "twitter:image":
			if u := normalizeImageURL(val, meta.FinalURL); u != "" && isLikelyProductImageURL(u) {
				metaImages = appendUniqueURL(metaImages, u)
			}
		case "og:price:amount", "product:price:amount":
			if meta.Price == 0 {
				meta.Price = parsePriceValue(val)
			}
		}
	}

	ldName, ldBrand, ldDesc, ldImages, ldPrice := extractJSONLDProduct(doc, meta.FinalURL)
	ssrTitle, ssrDesc, ssrBrand, ssrImages, ssrPrice := extractSSRStateMeta(doc, meta.FinalURL)

	for _, candidate := range []string{ldName, ssrTitle, ogTitle, twTitle, titleTag} {
		if cleaned := cleanAndFilterMetaTitle(candidate); cleaned != "" {
			meta.Title = cleaned
			break
		}
	}
	for _, candidate := range []string{ldDesc, ssrDesc, ogDesc, twDesc} {
		if candidate != "" && !isGenericMetaDescription(candidate) {
			meta.Description = candidate
			break
		}
	}
	if ssrDesc != "" && ssrDesc != meta.Description && len([]rune(ssrDesc)) > 30 {
		meta.BodyText = cleanPageBodyText(ssrDesc, 1800)
	}
	if len([]rune(meta.Description)) > 400 {
		meta.Description = string([]rune(meta.Description)[:400])
	}

	for _, group := range [][]string{ldImages, ssrImages, metaImages} {
		for _, u := range group {
			meta.ImageURLs = appendUniqueURL(meta.ImageURLs, u)
		}
	}
	if len(meta.ImageURLs) > 0 {
		meta.ImageURL = meta.ImageURLs[0]
	}

	if ldBrand != "" {
		meta.Brand = ldBrand
	} else if ssrBrand != "" {
		meta.Brand = ssrBrand
	}
	if meta.Price == 0 && ldPrice > 0 {
		meta.Price = ldPrice
	}
	if meta.Price == 0 && ssrPrice > 0 {
		meta.Price = ssrPrice
	}
	if meta.Price == 0 {
		if m := reJDPrice.FindStringSubmatch(doc); len(m) >= 2 {
			if p := parsePriceValue(m[1]); p > 0 && p < 500000 {
				meta.Price = p
			}
		}
	}

	return meta
}

// extractSSRStateMeta inspects embedded SSR state blobs such as Xiaohongshu's
// `window.__INITIAL_STATE__` (used on note/explore pages and SSR item pages)
// or Next.js `__NEXT_DATA__` to recover full title, body text, price, and images.
func extractSSRStateMeta(doc, baseURL string) (title, desc, brand string, images []string, price float64) {
	var rawJSON string
	if m := reInitialState.FindStringSubmatch(doc); len(m) >= 2 {
		rawJSON = strings.ReplaceAll(strings.TrimSpace(m[1]), ":undefined", ":null")
	} else if m := reNextDataScript.FindStringSubmatch(doc); len(m) >= 2 {
		rawJSON = strings.TrimSpace(m[1])
	}
	if rawJSON == "" {
		return "", "", "", nil, 0
	}

	var root any
	if err := json.Unmarshal([]byte(rawJSON), &root); err != nil {
		return "", "", "", nil, 0
	}

	var walk func(node any, depth int)
	walk = func(node any, depth int) {
		if depth > 14 {
			return
		}
		switch v := node.(type) {
		case map[string]any:
			for k, val := range v {
				lk := strings.ToLower(k)
				switch s := val.(type) {
				case string:
					cleaned := cleanMetaText(s)
					switch lk {
					case "title", "itemname", "goodsname", "productname", "name":
						if title == "" && len([]rune(cleaned)) >= 3 && cleanAndFilterMetaTitle(cleaned) != "" {
							// Avoid grabbing author nicknames or generic labels
							if !strings.Contains(lk, "user") && !strings.Contains(lk, "nick") {
								title = cleanAndFilterMetaTitle(cleaned)
							}
						}
					case "desc", "description", "content", "detail", "subtitle":
						if len([]rune(cleaned)) > len([]rune(desc)) && !isGenericMetaDescription(cleaned) {
							desc = cleaned
						}
					case "brandname", "brand":
						if brand == "" && cleaned != "" && !platformBrandNames[cleaned] {
							brand = cleaned
						}
					case "urldefault", "urlpre", "imageurl", "mainimage", "coverurl", "picurl", "goodsimage":
						if u := normalizeImageURL(s, baseURL); u != "" && isLikelyProductImageURL(u) {
							images = appendUniqueURL(images, u)
						}
					}
				case float64:
					if price == 0 && (lk == "price" || lk == "saleprice" || lk == "minprice" || lk == "finalprice") {
						if s > 0 && s < 500000 {
							price = s
						}
					}
				case []any:
					if lk == "imagelist" || lk == "images" || lk == "pics" || lk == "gallery" {
						for _, elem := range s {
							if uStr, ok := elem.(string); ok {
								if u := normalizeImageURL(uStr, baseURL); u != "" && isLikelyProductImageURL(u) {
									images = appendUniqueURL(images, u)
								}
							} else {
								walk(elem, depth+1)
							}
						}
					} else {
						walk(s, depth+1)
					}
				default:
					walk(val, depth+1)
				}
			}
		case []any:
			for _, elem := range v {
				walk(elem, depth+1)
			}
		}
	}
	walk(root, 0)
	if len(images) > 6 {
		images = images[:6]
	}
	return title, desc, brand, images, price
}

func extractJSONLDProduct(doc, baseURL string) (name, brand, desc string, images []string, price float64) {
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
			for _, u := range extractJSONLDImages(prod["image"], baseURL) {
				images = appendUniqueURL(images, u)
			}
			if price == 0 {
				price = extractJSONLDPrice(prod["offers"])
			}
			return name, brand, desc, images, price
		}
	}
	return "", "", "", nil, 0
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

func extractJSONLDImages(img any, baseURL string) []string {
	var out []string
	switch v := img.(type) {
	case string:
		if u := normalizeImageURL(v, baseURL); u != "" && isLikelyProductImageURL(u) {
			out = append(out, u)
		}
	case []any:
		for _, item := range v {
			for _, u := range extractJSONLDImages(item, baseURL) {
				out = appendUniqueURL(out, u)
			}
		}
	case map[string]any:
		if u, ok := v["url"].(string); ok {
			if norm := normalizeImageURL(u, baseURL); norm != "" && isLikelyProductImageURL(norm) {
				out = append(out, norm)
			}
		}
	}
	return out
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
		"京东验证", "jdr_shields", "risk_handler",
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
