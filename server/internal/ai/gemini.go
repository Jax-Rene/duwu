package ai

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	defaultBaseURL     = "https://generativelanguage.googleapis.com"
	defaultVisionModel = "gemini-4-hydrogen"
	defaultImageModel  = "gemini-nano-banana-3"
	apiRevisionHeader  = "2026-05-20"
)

var (
	ErrNotConfigured = errors.New("GEMINI_API_KEY is not configured")
	rePriceDigits    = regexp.MustCompile(`[0-9]+(?:\.[0-9]+)?`)
	validCategories  = map[string]bool{
		"数码": true,
		"摄影": true,
		"家居": true,
		"穿戴": true,
		"生活": true,
		"出行": true,
	}
	visionFallbacks = []string{
		"gemini-4-hydrogen",
		"gemini-3.5-flash-lite",
		"gemini-3-flash-preview",
		"gemini-3.1-flash-lite-preview",
		"gemini-3.5-flash",
	}
	imageFallbacks = []string{
		"gemini-nano-banana-3",
		"gemini-nano-banana-2.1",
		"gemini-3.1-flash-image",
		"gemini-3.1-flash-lite-image",
	}
)

type Config struct {
	APIKey      string `json:"apiKey,omitempty"`
	BaseURL     string `json:"baseUrl,omitempty"`
	VisionModel string `json:"visionModel,omitempty"`
	ImageModel  string `json:"imageModel,omitempty"`
}

type PublicConfig struct {
	Configured  bool   `json:"configured"`
	MaskedKey   string `json:"maskedKey"`
	BaseURL     string `json:"baseUrl"`
	VisionModel string `json:"visionModel"`
	ImageModel  string `json:"imageModel"`
}

type RecognizedItem struct {
	Name           string  `json:"name"`
	Brand          string  `json:"brand"`
	Category       string  `json:"category"`
	EstimatedPrice float64 `json:"estimatedPrice"`
	PurchaseDate   string  `json:"purchaseDate"`
	Channel        string  `json:"channel"`
	Room           string  `json:"room"`
	Container      string  `json:"container"`
	Note           string  `json:"note"`
}

type RecognizeResult struct {
	Item           RecognizedItem `json:"item"`
	StickerURL     string         `json:"stickerUrl"`
	OriginalURL    string         `json:"originalUrl"`
	VisionModel    string         `json:"visionModel"`
	ImageModelUsed string         `json:"imageModelUsed,omitempty"`
	Warning        string         `json:"warning,omitempty"`
}

type Service struct {
	mu             sync.RWMutex
	cfgPath        string
	uploadDir      string
	fileCfg        Config
	httpClient     *http.Client
	outboundClient *http.Client
}

func NewService(dataDir, uploadDir string) *Service {
	_ = os.MkdirAll(dataDir, 0o755)
	_ = os.MkdirAll(uploadDir, 0o755)
	s := &Service{
		cfgPath:   filepath.Join(dataDir, "ai_config.json"),
		uploadDir: uploadDir,
		httpClient: &http.Client{
			Timeout: 90 * time.Second,
		},
		outboundClient: newSafeOutboundClient(),
	}
	s.loadFromDisk()
	return s
}

func (s *Service) loadFromDisk() {
	b, err := os.ReadFile(s.cfgPath)
	if err != nil {
		return
	}
	var c Config
	if json.Unmarshal(b, &c) == nil {
		s.mu.Lock()
		s.fileCfg = c
		s.mu.Unlock()
	}
}

func (s *Service) effectiveConfig() Config {
	s.mu.RLock()
	c := s.fileCfg
	s.mu.RUnlock()

	if c.APIKey == "" {
		c.APIKey = strings.TrimSpace(os.Getenv("GEMINI_API_KEY"))
	}
	if c.BaseURL == "" {
		c.BaseURL = strings.TrimSpace(os.Getenv("GEMINI_BASE_URL"))
	}
	if c.BaseURL == "" {
		c.BaseURL = defaultBaseURL
	}
	c.BaseURL = strings.TrimRight(c.BaseURL, "/")

	if c.VisionModel == "" {
		c.VisionModel = strings.TrimSpace(os.Getenv("GEMINI_VISION_MODEL"))
	}
	if c.VisionModel == "" {
		c.VisionModel = defaultVisionModel
	}

	if c.ImageModel == "" {
		c.ImageModel = strings.TrimSpace(os.Getenv("GEMINI_IMAGE_MODEL"))
	}
	if c.ImageModel == "" {
		c.ImageModel = defaultImageModel
	}
	return c
}

func (s *Service) GetPublicConfig() PublicConfig {
	c := s.effectiveConfig()
	return PublicConfig{
		Configured:  c.APIKey != "",
		MaskedKey:   maskKey(c.APIKey),
		BaseURL:     c.BaseURL,
		VisionModel: c.VisionModel,
		ImageModel:  c.ImageModel,
	}
}

func (s *Service) SaveConfig(in Config) (PublicConfig, error) {
	s.mu.Lock()
	next := s.fileCfg
	if v := strings.TrimSpace(in.APIKey); v != "" {
		next.APIKey = v
	}
	if v := strings.TrimSpace(in.BaseURL); v != "" {
		next.BaseURL = strings.TrimRight(v, "/")
	}
	if v := strings.TrimSpace(in.VisionModel); v != "" {
		next.VisionModel = v
	}
	if v := strings.TrimSpace(in.ImageModel); v != "" {
		next.ImageModel = v
	}
	s.fileCfg = next
	s.mu.Unlock()

	raw, err := json.MarshalIndent(next, "", "  ")
	if err != nil {
		return PublicConfig{}, err
	}
	if err := os.WriteFile(s.cfgPath, raw, 0o600); err != nil {
		return PublicConfig{}, err
	}
	return s.GetPublicConfig(), nil
}

func maskKey(k string) string {
	if len(k) == 0 {
		return ""
	}
	if len(k) <= 8 {
		return "****"
	}
	return k[:4] + "••••" + k[len(k)-4:]
}

func (s *Service) saveUploadBytes(data []byte, ext string) (string, error) {
	sum := sha256.Sum256(data)
	filename := hex.EncodeToString(sum[:12]) + ext
	dst := filepath.Join(s.uploadDir, filename)
	if err := os.WriteFile(dst, data, 0o644); err != nil {
		return "", err
	}
	return "/uploads/" + filename, nil
}

// RecognizeAndIllustrate runs Gemini vision extraction AND Nano Banana hand-drawn
// sticker generation concurrently for minimum user wait time.
func (s *Service) RecognizeAndIllustrate(ctx context.Context, imgBytes []byte, mimeType string) (RecognizeResult, error) {
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		return RecognizeResult{}, ErrNotConfigured
	}

	ext := extFromMime(mimeType)
	origURL, err := s.saveUploadBytes(imgBytes, ext)
	if err != nil {
		return RecognizeResult{}, fmt.Errorf("save original photo: %w", err)
	}

	start := time.Now()
	imgB64 := base64.StdEncoding.EncodeToString(imgBytes)

	var (
		wg             sync.WaitGroup
		recItem        RecognizedItem
		visionModelHit string
		recErr         error
		stickerURL     string
		imageModelHit  string
		stickerErr     error
	)

	wg.Add(2)
	go func() {
		defer wg.Done()
		recItem, visionModelHit, recErr = s.recognizeItem(ctx, cfg, imgB64, mimeType)
	}()
	go func() {
		defer wg.Done()
		stickerBytes, stickerMime, modelUsed, err := s.generateHandDrawnSticker(ctx, cfg, imgB64, mimeType, "")
		if err != nil {
			stickerErr = err
			return
		}
		imageModelHit = modelUsed
		stickerURL, stickerErr = s.saveUploadBytes(stickerBytes, extFromMime(stickerMime))
	}()
	wg.Wait()

	// Rescue path: if image-to-sticker failed (e.g. cluttered/reflective photo or
	// transient image-edit refusal) but vision succeeded and it's not a Free Tier
	// quota lock, automatically draw the die-cut sticker from the recognized subject.
	if stickerErr != nil && recErr == nil && strings.TrimSpace(recItem.Name) != "" && !isFreeTierZeroError(stickerErr) {
		log.Printf("[ai] photo-to-sticker failed (%v), attempting text-to-sticker rescue for %q", stickerErr, recItem.Name)
		desc := strings.TrimSpace(strings.Join([]string{recItem.Brand, recItem.Name}, " "))
		if recItem.Note != "" {
			desc += " - " + recItem.Note
		}
		if rescueBytes, rescueMime, modelUsed, rescueErr := s.generateHandDrawnSticker(ctx, cfg, "", "", desc); rescueErr == nil {
			if url, saveErr := s.saveUploadBytes(rescueBytes, extFromMime(rescueMime)); saveErr == nil {
				stickerURL = url
				imageModelHit = modelUsed + " (subject-rescue)"
				stickerErr = nil
			}
		} else {
			log.Printf("[ai] text-to-sticker rescue also failed: %v", rescueErr)
		}
	}

	if recErr != nil && stickerErr != nil {
		log.Printf("[ai] recognize failed in %s: vision=%v; sticker=%v", time.Since(start).Round(time.Millisecond), recErr, stickerErr)
		return RecognizeResult{}, fmt.Errorf("vision: %s; sticker: %s", friendlyAIError(recErr), friendlyAIError(stickerErr))
	}

	if visionModelHit == "" {
		visionModelHit = cfg.VisionModel
	}
	if recErr != nil {
		// Sticker succeeded — keep a clean default item shell so user only types the name
		if recItem.Category == "" {
			recItem.Category = "生活"
		}
		if recItem.Room == "" {
			recItem.Room = "书房"
		}
	}
	res := RecognizeResult{
		Item:           recItem,
		StickerURL:     stickerURL,
		OriginalURL:    origURL,
		VisionModel:    visionModelHit,
		ImageModelUsed: imageModelHit,
	}
	if recErr != nil {
		res.Warning = "已生成手绘贴纸，物品名称识别暂未命中，请顺手补充名称"
	} else if stickerErr != nil {
		res.StickerURL = origURL
		res.Warning = "已自动识别物品信息；" + friendlyAIError(stickerErr)
	}
	log.Printf("[ai] recognize ok in %s vision=%s image=%s name=%q warn=%q",
		time.Since(start).Round(time.Millisecond), res.VisionModel, res.ImageModelUsed, res.Item.Name, res.Warning)
	return res, nil
}

// GenerateStickerFromText creates a hand-drawn watercolor-ink sticker purely from an item name/description.
func (s *Service) GenerateStickerFromText(ctx context.Context, name, brand, category string) (string, string, error) {
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		return "", "", ErrNotConfigured
	}
	desc := strings.TrimSpace(strings.Join([]string{brand, name}, " "))
	if category != "" {
		desc += " (" + category + ")"
	}
	imgBytes, mimeType, modelUsed, err := s.generateHandDrawnSticker(ctx, cfg, "", "", desc)
	if err != nil {
		return "", "", errors.New(friendlyAIError(err))
	}
	url, err := s.saveUploadBytes(imgBytes, extFromMime(mimeType))
	if err != nil {
		return "", "", err
	}
	return url, modelUsed, nil
}

type interactionResponse struct {
	ID     string `json:"id"`
	Status string `json:"status"`
	Steps  []struct {
		Type    string `json:"type"`
		Content []struct {
			Type     string `json:"type"`
			Text     string `json:"text"`
			Data     string `json:"data"`
			MimeType string `json:"mime_type"`
		} `json:"content"`
	} `json:"steps"`
	Error *struct {
		Code    any    `json:"code"`
		Message string `json:"message"`
	} `json:"error,omitempty"`
}

func (s *Service) postInteraction(ctx context.Context, cfg Config, payload map[string]any) (*interactionResponse, int, error) {
	raw, err := json.Marshal(payload)
	if err != nil {
		return nil, 0, err
	}
	endpoint := cfg.BaseURL + "/v1beta/interactions"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(raw))
	if err != nil {
		return nil, 0, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("x-goog-api-key", cfg.APIKey)
	req.Header.Set("Api-Revision", apiRevisionHeader)

	resp, err := s.httpClient.Do(req)
	if err != nil {
		return nil, 0, err
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, 25<<20))
	if err != nil {
		return nil, resp.StatusCode, err
	}

	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		msg := strings.TrimSpace(string(body))
		if len(msg) > 360 {
			msg = msg[:360]
		}
		return nil, resp.StatusCode, fmt.Errorf("gemini HTTP %d: %s", resp.StatusCode, msg)
	}

	var parsed interactionResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, resp.StatusCode, fmt.Errorf("decode interaction response: %w", err)
	}
	if parsed.Error != nil && parsed.Error.Message != "" {
		return nil, resp.StatusCode, errors.New(parsed.Error.Message)
	}
	return &parsed, resp.StatusCode, nil
}

func isFreeTierZeroError(err error) bool {
	if err == nil {
		return false
	}
	lower := strings.ToLower(err.Error())
	return strings.Contains(lower, "free tier") && strings.Contains(lower, "limit: 0")
}

func friendlyAIError(err error) string {
	if err == nil {
		return ""
	}
	msg := err.Error()
	lower := strings.ToLower(msg)
	if strings.Contains(lower, "free tier") && strings.Contains(lower, "limit: 0") {
		return "手绘贴纸暂未生成（已保留原图）：当前 Gemini API Key 处于 Free Tier，生图配额为 0。前往 aistudio.google.com/rate-limit 绑定结算账号开启 Tier 1 后即可自动生成手绘贴纸。"
	}
	if strings.Contains(lower, "service_unavailable") || strings.Contains(lower, "high demand") {
		return "Gemini 模型当前高负载，请稍后重试。"
	}
	if strings.Contains(lower, "context deadline exceeded") || strings.Contains(lower, "timeout") {
		return "模型响应超时，请稍后再试一次。"
	}
	return msg
}

func parseRecognizedItem(raw string) (RecognizedItem, error) {
	text := strings.TrimSpace(raw)
	// Strip markdown fences or surrounding prose by extracting outermost {...}
	if start := strings.IndexByte(text, '{'); start >= 0 {
		if end := strings.LastIndexByte(text, '}'); end > start {
			text = text[start : end+1]
		}
	}

	var obj map[string]any
	if err := json.Unmarshal([]byte(text), &obj); err != nil {
		return RecognizedItem{}, err
	}

	strField := func(k string) string {
		if v, ok := obj[k]; ok && v != nil {
			return strings.TrimSpace(fmt.Sprint(v))
		}
		return ""
	}

	price := 0.0
	if rawPrice, ok := obj["estimatedPrice"]; ok && rawPrice != nil {
		switch v := rawPrice.(type) {
		case float64:
			price = v
		case int:
			price = float64(v)
		case string:
			cleaned := strings.ReplaceAll(v, ",", "")
			if m := rePriceDigits.FindString(cleaned); m != "" {
				if parsed, err := strconv.ParseFloat(m, 64); err == nil {
					price = parsed
				}
			}
		}
	}

	item := RecognizedItem{
		Name:           strField("name"),
		Brand:          strField("brand"),
		Category:       normalizeCategory(strField("category")),
		EstimatedPrice: price,
		PurchaseDate:   normalizePurchaseDate(strField("purchaseDate"), nowShanghai()),
		Channel:        normalizeOptionalChannel(strField("channel")),
		Room:           strField("room"),
		Container:      strField("container"),
		Note:           strField("note"),
	}
	if item.Name == "" {
		return RecognizedItem{}, errors.New("vision returned empty item name")
	}
	if item.Brand == "" || strings.EqualFold(item.Brand, "unknown") || item.Brand == "未知" || item.Brand == "无" {
		item.Brand = "自选"
	}
	if item.Room == "" {
		item.Room = "书房"
	}
	return item, nil
}

func nowShanghai() time.Time {
	loc, err := time.LoadLocation("Asia/Shanghai")
	if err != nil {
		loc = time.FixedZone("CST", 8*3600)
	}
	return time.Now().In(loc)
}

var (
	reFullDate   = regexp.MustCompile(`(19\d{2}|20\d{2})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})`)
	reYearMonth  = regexp.MustCompile(`(19\d{2}|20\d{2})\s*[-/.年]\s*(\d{1,2})\s*月?`)
	reMonthDay   = regexp.MustCompile(`(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?`)
)

// normalizePurchaseDate converts common Chinese / slash / dot / partial date strings
// into strict YYYY-MM-DD, inferring the most recent past year when year is omitted.
func normalizePurchaseDate(raw string, now time.Time) string {
	s := strings.TrimSpace(raw)
	if s == "" || s == "无" || strings.EqualFold(s, "null") || strings.EqualFold(s, "none") {
		return ""
	}
	if strings.Contains(s, "今天") {
		return now.Format("2006-01-02")
	}
	if strings.Contains(s, "昨天") {
		return now.AddDate(0, 0, -1).Format("2006-01-02")
	}
	if strings.Contains(s, "前天") {
		return now.AddDate(0, 0, -2).Format("2006-01-02")
	}

	if m := reFullDate.FindStringSubmatch(s); len(m) == 4 {
		y, _ := strconv.Atoi(m[1])
		mo, _ := strconv.Atoi(m[2])
		d, _ := strconv.Atoi(m[3])
		if t := validDate(y, mo, d); !t.IsZero() {
			return t.Format("2006-01-02")
		}
	}
	if m := reYearMonth.FindStringSubmatch(s); len(m) == 3 {
		y, _ := strconv.Atoi(m[1])
		mo, _ := strconv.Atoi(m[2])
		if t := validDate(y, mo, 1); !t.IsZero() {
			return t.Format("2006-01-02")
		}
	}
	if m := reMonthDay.FindStringSubmatch(s); len(m) == 3 {
		mo, _ := strconv.Atoi(m[1])
		d, _ := strconv.Atoi(m[2])
		y := now.Year()
		if t := validDate(y, mo, d); !t.IsZero() {
			// If inferred date is more than 2 days in the future, it's from last year
			if t.After(now.AddDate(0, 0, 2)) {
				if prev := validDate(y-1, mo, d); !prev.IsZero() {
					return prev.Format("2006-01-02")
				}
			}
			return t.Format("2006-01-02")
		}
	}
	return ""
}

func validDate(y, m, d int) time.Time {
	if y < 1990 || y > 2099 || m < 1 || m > 12 || d < 1 || d > 31 {
		return time.Time{}
	}
	t := time.Date(y, time.Month(m), d, 0, 0, 0, 0, time.UTC)
	if t.Year() != y || int(t.Month()) != m || t.Day() != d {
		return time.Time{}
	}
	return t
}

func normalizeOptionalChannel(raw string) string {
	s := strings.TrimSpace(raw)
	if s == "" || s == "无" || s == "未知" || strings.EqualFold(s, "unknown") || strings.EqualFold(s, "none") {
		return ""
	}
	p := normalizePlatform(s)
	if p == "其他" {
		if len([]rune(s)) <= 8 {
			return s
		}
		return ""
	}
	return p
}

func normalizeCategory(cat string) string {
	if validCategories[cat] {
		return cat
	}
	switch {
	case strings.Contains(cat, "数码"), strings.Contains(cat, "电子"), strings.Contains(cat, "手机"), strings.Contains(cat, "电脑"):
		return "数码"
	case strings.Contains(cat, "摄"), strings.Contains(cat, "相机"), strings.Contains(cat, "镜头"):
		return "摄影"
	case strings.Contains(cat, "家"), strings.Contains(cat, "桌"), strings.Contains(cat, "灯"):
		return "家居"
	case strings.Contains(cat, "穿"), strings.Contains(cat, "表"), strings.Contains(cat, "鞋"), strings.Contains(cat, "衣"), strings.Contains(cat, "包"):
		return "穿戴"
	case strings.Contains(cat, "行"), strings.Contains(cat, "旅"), strings.Contains(cat, "车"), strings.Contains(cat, "户外"):
		return "出行"
	default:
		return "生活"
	}
}

func (s *Service) recognizeItem(ctx context.Context, cfg Config, imgB64, mimeType string) (RecognizedItem, string, error) {
	today := nowShanghai().Format("2006-01-02")
	prompt := fmt.Sprintf(`你是一个极简个人物品收纳应用「渡物」的视觉识别助手。今天是 %s。
请识别照片中最核心的主体物品（如果是电商订单详情截图、付款账单、转转/闲鱼交易截图、购物小票或发票，请重点提取商品名、实付价格、下单/购买日期和购买平台），返回严格 JSON：
重要原则：
1. 优先准确识别物品主体品类与外观特征；看得清具体型号/品牌就写，看不清具体品牌或型号完全没关系，绝对不要因此拒答或留空，直接给简洁自然的中文主体名即可（如「黑色陶瓷马克杯」「折叠屏智能手机」「棕色皮质卡包」）。
2. 请非常仔细地扫视画面角落与文字区域，寻找任何购买/下单/付款/成交/开票日期（如「下单时间」「付款时间」「成交时间」「2025-11-11」「2025/03/26」「2025.08.10」「11月18日」「昨天」等），统一转换为 YYYY-MM-DD 填进 purchaseDate；若纯实物照片确实没有任何日期文字，则 purchaseDate 填 ""。
字段要求：
- name: 简洁准确的中文物品名称（不超过 18 字，去除促销营销词）
- brand: 品牌名（看不清或无标时直接写 "自选"）
- category: 必须从 ["数码", "摄影", "家居", "穿戴", "生活", "出行"] 中选最贴近的一个
- estimatedPrice: 合理的人民币价格（纯数字，如 1299；如果是订单/小票截图请严格提取实付款/总价）
- purchaseDate: YYYY-MM-DD 格式购买日期（若截图无任何日期线索则填 ""；若只有月日如 11-18 请结合今天 %s 推断年份）
- channel: 购买渠道/平台（如 "京东"、"转转"、"淘宝"、"闲鱼"、"拼多多"、"抖音"、"Apple"、"线下"；纯实物看不出渠道填 ""）
- room: 推荐存放房间（从 "书房", "客厅", "卧室", "玄关", "随身", "储物间" 中选最合适的）
- container: 推荐具体位置（如 "桌面", "防潮箱", "床头柜", "通勤包", "咖啡角"）
- note: 一句简短克制的物志描述（12-26 字，描述外观/材质/成色或用途，无营销腔，无 emoji）`, today, today)

	candidates := []string{cfg.VisionModel}
	for _, fb := range visionFallbacks {
		if fb != cfg.VisionModel {
			candidates = append(candidates, fb)
		}
	}

	var lastErr error
	for _, modelName := range candidates {
		payload := map[string]any{
			"model": modelName,
			"store": false,
			"input": []map[string]any{
				{
					"type":      "image",
					"mime_type": mimeType,
					"data":      imgB64,
				},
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
						"name":           map[string]any{"type": "string"},
						"brand":          map[string]any{"type": "string"},
						"category":       map[string]any{"type": "string", "enum": []string{"数码", "摄影", "家居", "穿戴", "生活", "出行"}},
						"estimatedPrice": map[string]any{"type": "number"},
						"purchaseDate":   map[string]any{"type": "string"},
						"channel":        map[string]any{"type": "string"},
						"room":           map[string]any{"type": "string"},
						"container":      map[string]any{"type": "string"},
						"note":           map[string]any{"type": "string"},
					},
					"required": []string{"name", "brand", "category", "estimatedPrice", "purchaseDate", "channel", "room", "container", "note"},
				},
			},
		}

		attemptCtx, cancel := context.WithTimeout(ctx, 18*time.Second)
		resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
		cancel()
		if err != nil {
			log.Printf("[ai] vision %s failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}

		text := extractOutputText(resp)
		if text == "" {
			log.Printf("[ai] vision %s returned empty text", modelName)
			lastErr = fmt.Errorf("%s: empty vision response", modelName)
			continue
		}

		item, err := parseRecognizedItem(text)
		if err != nil {
			log.Printf("[ai] vision %s parse failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s parse vision json: %w", modelName, err)
			continue
		}
		return item, modelName, nil
	}

	return RecognizedItem{}, "", lastErr
}

func (s *Service) generateHandDrawnSticker(ctx context.Context, cfg Config, imgB64, mimeType, textSubject string) ([]byte, string, string, error) {
	var prompt string
	if imgB64 != "" {
		prompt = `Transform the single clearest foreground physical object in this photo into a charming die-cut vinyl sticker illustration.
Even if the photo is casual, slightly angled, unbranded, dimly lit, or partially held, always identify the single main physical object and draw it cleanly as a complete standalone object.
Art style: bold, crisp dark charcoal hand-inked outlines with clean, vibrant cel-shaded flat gouache color blocks and crisp graphic highlights and shadows, slightly stylized illustrated proportions while faithfully preserving the object's exact silhouette, signature colors, textures, and accessories from the photo.
Remove the entire original background, tables, shelves, bags, hands, and clutter — isolate ONLY the single main physical object itself (do not add people, extra props, or watermarks).
Wrap the isolated illustrated object in a clean, uniform thick white die-cut vinyl sticker border (#FFFFFF) with a crisp subtle outer gray-green edge shadow so it looks like a tactile peel-and-stick die-cut sticker.
Center the die-cut sticker cleanly with generous 18% empty margin on all four sides against a completely flat, solid, uniform soft off-white background (#F3F3F1). No text overlays, no watermarks.`
	} else {
		prompt = fmt.Sprintf(`Draw a single charming die-cut vinyl sticker illustration of "%s" from a clean 3/4 product perspective.
Art style: bold, crisp dark charcoal hand-inked outlines with clean, vibrant cel-shaded flat gouache color blocks and crisp graphic highlights and shadows, charming slightly stylized illustrated proportions.
Wrap the isolated illustrated object in a clean, uniform thick white die-cut vinyl sticker border (#FFFFFF) with a crisp subtle outer gray-green edge shadow so it looks like a tactile peel-and-stick die-cut sticker.
Center the die-cut sticker cleanly with generous 18%% empty margin on all four sides against a completely flat, solid, uniform soft off-white background (#F3F3F1). No text overlays, no watermarks, no extra clutter.`, textSubject)
	}

	// Build prioritized candidate list starting with configured model, then automatic fallbacks
	candidates := []string{cfg.ImageModel}
	for _, fb := range imageFallbacks {
		if fb != cfg.ImageModel {
			candidates = append(candidates, fb)
		}
	}

	var lastErr error
	for _, modelName := range candidates {
		inputParts := make([]map[string]any, 0, 2)
		if imgB64 != "" {
			inputParts = append(inputParts, map[string]any{
				"type":      "image",
				"mime_type": mimeType,
				"data":      imgB64,
			})
		}
		inputParts = append(inputParts, map[string]any{
			"type": "text",
			"text": prompt,
		})

		payload := map[string]any{
			"model":               modelName,
			"store":               false,
			"response_modalities": []string{"image"},
			"response_format": map[string]any{
				"type":         "image",
				"aspect_ratio": "1:1",
				"image_size":   "1K",
				"mime_type":    "image/jpeg",
			},
			"input": inputParts,
		}

		attemptCtx, cancel := context.WithTimeout(ctx, 32*time.Second)
		resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
		cancel()
		if err != nil {
			log.Printf("[ai] image %s failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}
		rawBytes, outMime, ok := extractOutputImage(resp)
		if !ok {
			log.Printf("[ai] image %s returned no image output", modelName)
			lastErr = fmt.Errorf("%s returned no image output", modelName)
			continue
		}
		return rawBytes, outMime, modelName, nil
	}

	return nil, "", "", lastErr
}

func extractOutputText(resp *interactionResponse) string {
	if resp == nil || len(resp.Steps) == 0 {
		return ""
	}
	// Walk backwards to collect the trailing consecutive model_output steps,
	// matching the Interactions API output_text semantics when tool steps
	// (e.g. google_search_call / google_search_result) precede final output.
	end := len(resp.Steps) - 1
	for end >= 0 && resp.Steps[end].Type != "model_output" {
		end--
	}
	if end < 0 {
		return ""
	}
	start := end
	for start >= 0 && resp.Steps[start].Type == "model_output" {
		start--
	}
	var parts []string
	for i := start + 1; i <= end; i++ {
		for _, c := range resp.Steps[i].Content {
			if c.Type == "text" && c.Text != "" {
				parts = append(parts, c.Text)
			}
		}
	}
	return strings.Join(parts, "")
}

func extractOutputImage(resp *interactionResponse) ([]byte, string, bool) {
	for i := len(resp.Steps) - 1; i >= 0; i-- {
		st := resp.Steps[i]
		if st.Type != "model_output" {
			continue
		}
		for j := len(st.Content) - 1; j >= 0; j-- {
			c := st.Content[j]
			if c.Type == "image" && c.Data != "" {
				decoded, err := base64.StdEncoding.DecodeString(c.Data)
				if err == nil && len(decoded) > 0 {
					mime := c.MimeType
					if mime == "" {
						mime = http.DetectContentType(decoded)
					}
					return decoded, mime, true
				}
			}
		}
	}
	return nil, "", false
}

func extFromMime(mime string) string {
	switch strings.ToLower(mime) {
	case "image/png":
		return ".png"
	case "image/webp":
		return ".webp"
	default:
		return ".jpg"
	}
}
