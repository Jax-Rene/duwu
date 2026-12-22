package ai

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strconv"
	"strings"
	"time"
)

type ResaleExtra struct {
	Name   string  `json:"name"`
	Amount float64 `json:"amount"`
}

type ResaleRequest struct {
	Name         string        `json:"name"`
	Brand        string        `json:"brand"`
	Category     string        `json:"category"`
	Price        float64       `json:"price"`
	PurchaseDate string        `json:"purchaseDate"`
	HeldDays     int           `json:"heldDays"`
	Channel      string        `json:"channel"`
	Note         string        `json:"note"`
	WarrantyEnd  string        `json:"warrantyEnd"`
	Condition    string        `json:"condition"` // e.g. 99新 / 95新 / 轻微使用痕迹
	Platform     string        `json:"platform"`  // e.g. 闲鱼 / 转转 / 朋友圈
	Extras       []ResaleExtra `json:"extras"`
}

type ResaleResult struct {
	Title           string   `json:"title"`
	Body            string   `json:"body"`
	Highlights      []string `json:"highlights"`
	SuggestedMin    float64  `json:"suggestedMin"`
	SuggestedMax    float64  `json:"suggestedMax"`
	SuggestedReason string   `json:"suggestedReason"`
	VisionModel     string   `json:"visionModel,omitempty"`
}

// GenerateResaleCopy generates an honest, structured secondhand marketplace listing
// (Xianyu / Zhuanzhuan / Moments) and a reasonable recovery price range using Gemini.
func (s *Service) GenerateResaleCopy(ctx context.Context, req ResaleRequest) (ResaleResult, error) {
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		return ResaleResult{}, ErrNotConfigured
	}
	if strings.TrimSpace(req.Name) == "" {
		return ResaleResult{}, errors.New("物品名称不能为空")
	}

	platform := strings.TrimSpace(req.Platform)
	if platform == "" {
		platform = "闲鱼"
	}
	condition := strings.TrimSpace(req.Condition)
	if condition == "" {
		condition = "95新，功能完好"
	}

	var extrasText []string
	var extrasTotal float64
	for _, ex := range req.Extras {
		if strings.TrimSpace(ex.Name) == "" {
			continue
		}
		extrasTotal += ex.Amount
		extrasText = append(extrasText, fmt.Sprintf("%s（¥%.0f）", ex.Name, ex.Amount))
	}

	prompt := fmt.Sprintf(`你是一位克制、真诚、懂行情的个人闲置出物文案助手，服务于极简个人物品管理应用「渡物」。
请根据下面的物品档案，为用户生成一段适合发布在「%s」的个人自用闲置挂售文案，以及合理的二手回血价区间，返回严格 JSON：
- title: 商品标题（简洁有搜索关键词，包含品牌/型号/成色，22字以内，不要堆砌垃圾词）
- body: 挂售正文（分段清晰、真诚个人自用口吻、交代购入时间/渠道/使用情况/配件清单/保修情况与发货说明，不要浮夸营销、不要编造未提供的配件或发票，120-260字）
- highlights: 3条简短卖点标签（每条不超过12字，字符串数组）
- suggestedMin: 建议回血价下限（人民币纯数字，结合品类折旧、持有天数与成色给出务实参考）
- suggestedMax: 建议回血价上限（人民币纯数字，大于等于 suggestedMin）
- suggestedReason: 一句话说明估价依据（25字以内）

物品档案：
- 名称：%s
- 品牌：%s
- 品类：%s
- 原始购入价：¥%.0f（含附件/额外投入总计 ¥%.0f）
- 购入日期：%s（已持有约 %d 天）
- 购入渠道：%s
- 保修截止：%s
- 成色自述：%s
- 附带配件/额外记录：%s
- 备注：%s`,
		platform,
		req.Name,
		fallbackStr(req.Brand, "未标注"),
		fallbackStr(req.Category, "生活"),
		req.Price,
		req.Price+extrasTotal,
		fallbackStr(req.PurchaseDate, "未记录"),
		req.HeldDays,
		fallbackStr(req.Channel, "未记录"),
		fallbackStr(req.WarrantyEnd, "无记录"),
		condition,
		fallbackStr(strings.Join(extrasText, "、"), "无额外记录"),
		fallbackStr(req.Note, "无"),
	)

	candidates := []string{cfg.VisionModel}
	for _, fb := range visionFallbacks {
		if fb != cfg.VisionModel {
			candidates = append(candidates, fb)
		}
	}

	start := time.Now()
	var lastErr error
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
						"title":           map[string]any{"type": "string"},
						"body":            map[string]any{"type": "string"},
						"highlights":      map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
						"suggestedMin":    map[string]any{"type": "number"},
						"suggestedMax":    map[string]any{"type": "number"},
						"suggestedReason": map[string]any{"type": "string"},
					},
					"required": []string{"title", "body", "highlights", "suggestedMin", "suggestedMax", "suggestedReason"},
				},
			},
		}

		attemptCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
		resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
		cancel()
		if err != nil {
			log.Printf("[ai] resale-copy %s failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}

		text := extractOutputText(resp)
		if text == "" {
			lastErr = fmt.Errorf("%s: empty resale response", modelName)
			continue
		}

		res, err := parseResaleJSON(text)
		if err != nil {
			log.Printf("[ai] resale-copy %s json failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s parse resale json: %w", modelName, err)
			continue
		}
		res.VisionModel = modelName
		log.Printf("[ai] resale-copy ok in %s model=%s item=%q range=%.0f-%.0f",
			time.Since(start).Round(time.Millisecond), modelName, req.Name, res.SuggestedMin, res.SuggestedMax)
		return res, nil
	}

	return ResaleResult{}, errors.New(friendlyAIError(lastErr))
}

func parseResaleJSON(raw string) (ResaleResult, error) {
	cleaned := strings.TrimSpace(raw)
	if start := strings.IndexByte(cleaned, '{'); start >= 0 {
		if end := strings.LastIndexByte(cleaned, '}'); end > start {
			cleaned = cleaned[start : end+1]
		}
	}
	var m map[string]any
	if err := json.Unmarshal([]byte(cleaned), &m); err != nil {
		return ResaleResult{}, err
	}
	strVal := func(v any) string {
		if v == nil {
			return ""
		}
		return strings.TrimSpace(fmt.Sprint(v))
	}
	floatVal := func(v any) float64 {
		switch x := v.(type) {
		case float64:
			return x
		case int:
			return float64(x)
		case string:
			c := strings.ReplaceAll(x, ",", "")
			if hit := rePriceDigits.FindString(c); hit != "" {
				if f, err := strconv.ParseFloat(hit, 64); err == nil {
					return f
				}
			}
		}
		return 0
	}

	res := ResaleResult{
		Title:           strVal(m["title"]),
		Body:            strVal(m["body"]),
		SuggestedMin:    floatVal(m["suggestedMin"]),
		SuggestedMax:    floatVal(m["suggestedMax"]),
		SuggestedReason: strVal(m["suggestedReason"]),
	}
	if arr, ok := m["highlights"].([]any); ok {
		for _, v := range arr {
			if s := strVal(v); s != "" {
				res.Highlights = append(res.Highlights, s)
			}
		}
	}
	if res.Highlights == nil {
		res.Highlights = []string{}
	}
	if res.SuggestedMax < res.SuggestedMin {
		res.SuggestedMax = res.SuggestedMin
	}
	if res.Title == "" && res.Body == "" {
		return ResaleResult{}, errors.New("empty resale content")
	}
	return res, nil
}

func fallbackStr(v, def string) string {
	v = strings.TrimSpace(v)
	if v == "" {
		return def
	}
	return v
}
