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
	"net/http"
	"os"
	"path/filepath"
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
	imageFallbacks   = []string{
		"gemini-nano-banana-3",
		"gemini-nano-banana-2.1",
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
	mu         sync.RWMutex
	cfgPath    string
	uploadDir  string
	fileCfg    Config
	httpClient *http.Client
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

	imgB64 := base64.StdEncoding.EncodeToString(imgBytes)

	var (
		wg            sync.WaitGroup
		recItem       RecognizedItem
		recErr        error
		stickerURL    string
		imageModelHit string
		stickerErr    error
	)

	wg.Add(2)
	go func() {
		defer wg.Done()
		recItem, recErr = s.recognizeItem(ctx, cfg, imgB64, mimeType)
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

	if recErr != nil && stickerErr != nil {
		return RecognizeResult{}, fmt.Errorf("vision: %v; sticker: %v", recErr, stickerErr)
	}

	res := RecognizeResult{
		Item:           recItem,
		StickerURL:     stickerURL,
		OriginalURL:    origURL,
		VisionModel:    cfg.VisionModel,
		ImageModelUsed: imageModelHit,
	}
	if recErr != nil {
		res.Warning = "物品文字识别失败，请手动补充名称：" + recErr.Error()
	} else if stickerErr != nil {
		res.StickerURL = origURL
		res.Warning = "手绘贴图生成失败，已暂用原图：" + stickerErr.Error()
	}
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
		return "", "", err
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

func (s *Service) recognizeItem(ctx context.Context, cfg Config, imgB64, mimeType string) (RecognizedItem, error) {
	prompt := `你是一个极简个人资产收纳应用「归物」的视觉识别助手。
请仔细识别这张照片中的核心物品（如果是电商订单或商品截图，请直接提取截图中的商品名、品牌和价格），返回严格 JSON：
- name: 简洁准确的中文物品名称（尽量包含具体型号，如 "Sony WH-1000XM5 耳机" 或 "手冲陶瓷滤杯"，不超过 18 字）
- brand: 品牌名（不确定时写 "自选"）
- category: 必须严格从 ["数码", "摄影", "家居", "穿戴", "生活", "出行"] 中选一个
- estimatedPrice: 合理的人民币参考价（纯数字，如 1299；如果是订单截图请提取真实价格）
- room: 推荐存放房间（从 "书房", "客厅", "卧室", "玄关", "随身", "储物间" 中选最合适的）
- container: 推荐具体位置（如 "桌面", "防潮箱", "床头柜", "通勤包", "咖啡角"）
- note: 一句简短克制的物志描述（15-28 字，不要营销腔，无 emoji）`

	payload := map[string]any{
		"model": cfg.VisionModel,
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
					"room":           map[string]any{"type": "string"},
					"container":      map[string]any{"type": "string"},
					"note":           map[string]any{"type": "string"},
				},
				"required": []string{"name", "brand", "category", "estimatedPrice", "room", "container", "note"},
			},
		},
	}

	resp, _, err := s.postInteraction(ctx, cfg, payload)
	if err != nil {
		return RecognizedItem{}, err
	}

	text := extractOutputText(resp)
	if text == "" {
		return RecognizedItem{}, errors.New("empty vision response")
	}
	text = strings.TrimSpace(text)
	text = strings.TrimPrefix(text, "```json")
	text = strings.TrimPrefix(text, "```")
	text = strings.TrimSuffix(text, "```")
	text = strings.TrimSpace(text)

	var item RecognizedItem
	if err := json.Unmarshal([]byte(text), &item); err != nil {
		return RecognizedItem{}, fmt.Errorf("parse vision json: %w", err)
	}
	if item.Category == "" {
		item.Category = "生活"
	}
	if item.Room == "" {
		item.Room = "书房"
	}
	return item, nil
}

func (s *Service) generateHandDrawnSticker(ctx context.Context, cfg Config, imgB64, mimeType, textSubject string) ([]byte, string, string, error) {
	var prompt string
	if imgB64 != "" {
		prompt = `Transform the single main physical object in this photo into an exquisite, minimalist hand-drawn illustration sticker in Japanese zakka / Hobonichi journal / MUJI watercolor-and-fineliner style.
Use delicate warm charcoal ink outlines with soft, natural, understated mineral watercolor washes and gentle paper-grain texture. Faithfully preserve the exact silhouette, proportions, materials, and signature color details of the object in the photo.
Remove the entire original background and any hands/clutter. Place ONLY the single isolated object centered cleanly with generous 22% empty margin on all four sides on a completely flat, solid, uniform warm rice-paper background (#F3F3F1) with a whisper-soft hand-painted contact shadow directly beneath the object.
No text, no labels, no sticker die-cut white outline, no borders, no frames.`
	} else {
		prompt = fmt.Sprintf(`Draw a single exquisite, minimalist hand-drawn illustration sticker of "%s" in Japanese zakka / Hobonichi journal / MUJI watercolor-and-fineliner style.
Use delicate warm charcoal ink outlines with soft, understated mineral watercolor shading and gentle paper texture, drawn from a clean 3/4 product perspective.
Center ONLY the single isolated object with generous 22%% empty margin on all four sides on a completely flat, solid, uniform warm rice-paper background (#F3F3F1) with a whisper-soft watercolor contact shadow underneath.
No text, no labels, no borders, no frames, no clutter.`, textSubject)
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

		resp, _, err := s.postInteraction(ctx, cfg, payload)
		if err != nil {
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}
		rawBytes, outMime, ok := extractOutputImage(resp)
		if !ok {
			lastErr = fmt.Errorf("%s returned no image output", modelName)
			continue
		}
		return rawBytes, outMime, modelName, nil
	}

	return nil, "", "", lastErr
}

func extractOutputText(resp *interactionResponse) string {
	var parts []string
	for _, st := range resp.Steps {
		if st.Type != "model_output" {
			continue
		}
		for _, c := range st.Content {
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
