package ai

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"strconv"
	"strings"
	"time"
)

type ParsedOrder struct {
	Name         string  `json:"name"`
	Brand        string  `json:"brand"`
	Category     string  `json:"category"`
	Price        float64 `json:"price"`
	PurchaseDate string  `json:"purchaseDate"`
	Platform     string  `json:"platform"`
	OrderStatus  string  `json:"orderStatus"` // "completed" or "cancelled"
	IsConsumable bool    `json:"isConsumable"`
	Room         string  `json:"room"`
	Container    string  `json:"container"`
	Note         string  `json:"note"`
}

type ParseOrdersResult struct {
	Orders      []ParsedOrder `json:"orders"`
	Platform    string        `json:"platform"`
	VisionModel string        `json:"visionModel"`
}

// ParseOrderScreenshot extracts one or many purchase records from an e-commerce
// order list, order detail, or tall long screenshot (JD, Zhuanzhuan, Taobao, Xianyu, etc.).
func (s *Service) ParseOrderScreenshot(ctx context.Context, imgBytes []byte, mimeType string) (ParseOrdersResult, error) {
	cfg := s.effectiveConfig()
	if cfg.APIKey == "" {
		return ParseOrdersResult{}, ErrNotConfigured
	}

	start := time.Now()
	imgB64 := base64.StdEncoding.EncodeToString(imgBytes)

	loc, err := time.LoadLocation("Asia/Shanghai")
	if err != nil {
		loc = time.FixedZone("CST", 8*3600)
	}
	today := time.Now().In(loc).Format("2006-01-02")

	prompt := fmt.Sprintf(`你是一个个人物品资产管理应用「渡物」的电商平台图片解析助手。今天是 %s。
请仔细阅读这张图片（可能是京东、淘宝、天猫、小红书、得物、拼多多、抖音商城、转转、闲鱼、Apple Store 或其他平台的订单列表、长截图、订单详情页，或单件商品详情页截图），提取画面中**所有清晰可见的独立商品/订单**，返回严格 JSON 对象：
{
  "platform": "截图主平台（京东/淘宝/小红书/得物/拼多多/抖音商城/转转/闲鱼/Apple/其他）",
  "orders": [
    {
      "name": "清洗后的简洁商品名称（去除【百亿补贴】【自营】【官方正品】【现货速发】等营销词，保留品牌+核心型号/规格，不超过 22 字）",
      "brand": "品牌名（看不出或二手无标写 自选）",
      "category": "必须从 [数码, 摄影, 家居, 穿戴, 生活, 出行] 中选最贴切的一个",
      "price": 1299.0,
      "purchaseDate": "YYYY-MM-DD（从截图下单时间/付款时间提取；若只显示月-日如 11-18 请结合今天 %s 推断年份；若截图是商品详情页或完全未显示日期则留空字符串 \"\"）",
      "platform": "所属平台（京东/淘宝/小红书/得物/拼多多/抖音商城/转转/闲鱼/Apple/其他）",
      "orderStatus": "已完成/待收货/待评价/交易成功/已签收 填 \"completed\"；已取消/已退款/交易关闭/售后退货 填 \"cancelled\"",
      "isConsumable": false,
      "room": "推荐存放房间（书房/客厅/卧室/玄关/随身/储物间）",
      "container": "推荐位置（如 桌面/防潮箱/通勤包/衣柜/厨房）",
      "note": "简短克制备注（10-24字，如转转/闲鱼订单可保留成色如「转转购入，95新」或主要配置，无营销腔无 emoji）"
    }
  ]
}
解析要点：
1. 价格优先取「实付款 / 实付金额 / 到手价」，若无则取商品单价，纯数字。
2. 同一张长截图里如果有 3 笔、5 笔甚至 10 笔订单，请全部逐条提取，不要遗漏。
3. 如果某笔订单是纯消耗品/虚拟服务（如外卖、饮料零食、纸巾、生鲜蔬菜、话费充值、快递费、视频会员），请把 isConsumable 设为 true；耐用实物（数码、相机、家居、服饰鞋包、工具、杯具等）设为 false。
4. 如果订单明显是「已取消」「已退款」「交易关闭」，请把 orderStatus 设为 "cancelled"。
5. 若截图中确实没有任何订单条目，返回 {"platform":"其他","orders":[]}。`, today, today)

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
						"platform": map[string]any{"type": "string"},
						"orders": map[string]any{
							"type": "array",
							"items": map[string]any{
								"type": "object",
								"properties": map[string]any{
									"name":         map[string]any{"type": "string"},
									"brand":        map[string]any{"type": "string"},
									"category":     map[string]any{"type": "string"},
									"price":        map[string]any{"type": "number"},
									"purchaseDate": map[string]any{"type": "string"},
									"platform":     map[string]any{"type": "string"},
									"orderStatus":  map[string]any{"type": "string"},
									"isConsumable": map[string]any{"type": "boolean"},
									"room":         map[string]any{"type": "string"},
									"container":    map[string]any{"type": "string"},
									"note":         map[string]any{"type": "string"},
								},
								"required": []string{"name", "brand", "category", "price", "platform", "orderStatus", "isConsumable"},
							},
						},
					},
					"required": []string{"platform", "orders"},
				},
			},
		}

		attemptCtx, cancel := context.WithTimeout(ctx, 28*time.Second)
		resp, _, err := s.postInteraction(attemptCtx, cfg, payload)
		cancel()
		if err != nil {
			log.Printf("[ai] parse-orders %s failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s: %w", modelName, err)
			continue
		}

		text := extractOutputText(resp)
		if text == "" {
			log.Printf("[ai] parse-orders %s returned empty text", modelName)
			lastErr = fmt.Errorf("%s: empty order response", modelName)
			continue
		}

		parsed, err := parseOrdersJSON(text)
		if err != nil {
			log.Printf("[ai] parse-orders %s parse failed: %v", modelName, err)
			lastErr = fmt.Errorf("%s parse orders json: %w", modelName, err)
			continue
		}
		parsed.VisionModel = modelName
		log.Printf("[ai] parse-orders ok in %s vision=%s platform=%s count=%d",
			time.Since(start).Round(time.Millisecond), modelName, parsed.Platform, len(parsed.Orders))
		return parsed, nil
	}

	return ParseOrdersResult{}, errors.New(friendlyAIError(lastErr))
}

func parseOrdersJSON(raw string) (ParseOrdersResult, error) {
	text := strings.TrimSpace(raw)
	if start := strings.IndexByte(text, '{'); start >= 0 {
		if end := strings.LastIndexByte(text, '}'); end > start {
			text = text[start : end+1]
		}
	}

	var envelope struct {
		Platform string           `json:"platform"`
		Orders   []map[string]any `json:"orders"`
	}
	if err := json.Unmarshal([]byte(text), &envelope); err != nil {
		return ParseOrdersResult{}, err
	}

	topPlatform := normalizePlatform(envelope.Platform)
	out := make([]ParsedOrder, 0, len(envelope.Orders))
	for _, row := range envelope.Orders {
		str := func(k string) string {
			if v, ok := row[k]; ok && v != nil {
				return strings.TrimSpace(fmt.Sprint(v))
			}
			return ""
		}

		name := str("name")
		if name == "" {
			continue
		}

		price := 0.0
		if rawPrice, ok := row["price"]; ok && rawPrice != nil {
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
		if platform == "其他" && topPlatform != "其他" {
			platform = topPlatform
		}

		status := "completed"
		rawStatus := strings.ToLower(str("orderStatus"))
		if strings.Contains(rawStatus, "cancel") || strings.Contains(rawStatus, "refund") ||
			strings.Contains(rawStatus, "取消") || strings.Contains(rawStatus, "退款") ||
			strings.Contains(rawStatus, "关闭") || strings.Contains(rawStatus, "退货") {
			status = "cancelled"
		}

		isConsumable := false
		if v, ok := row["isConsumable"].(bool); ok {
			isConsumable = v
		}

		pDate := normalizePurchaseDate(str("purchaseDate"), nowShanghai())

		room := str("room")
		if room == "" {
			room = "书房"
		}

		out = append(out, ParsedOrder{
			Name:         name,
			Brand:        brand,
			Category:     normalizeCategory(str("category")),
			Price:        price,
			PurchaseDate: pDate,
			Platform:     platform,
			OrderStatus:  status,
			IsConsumable: isConsumable,
			Room:         room,
			Container:    str("container"),
			Note:         str("note"),
		})
	}

	return ParseOrdersResult{
		Orders:   out,
		Platform: topPlatform,
	}, nil
}

func normalizePlatform(p string) string {
	s := strings.ToLower(strings.TrimSpace(p))
	switch {
	case strings.Contains(s, "京东"), strings.Contains(s, "jd"):
		return "京东"
	case strings.Contains(s, "转转"), strings.Contains(s, "zhuan"):
		return "转转"
	case strings.Contains(s, "淘宝"), strings.Contains(s, "天猫"), strings.Contains(s, "taobao"), strings.Contains(s, "tmall"):
		return "淘宝"
	case strings.Contains(s, "闲鱼"), strings.Contains(s, "xianyu"):
		return "闲鱼"
	case strings.Contains(s, "拼多多"), strings.Contains(s, "pdd"):
		return "拼多多"
	case strings.Contains(s, "apple"), strings.Contains(s, "苹果"):
		return "Apple"
	case strings.Contains(s, "得物"), strings.Contains(s, "poizon"), strings.Contains(s, "dewu"):
		return "得物"
	case strings.Contains(s, "抖音"), strings.Contains(s, "douyin"), strings.Contains(s, "抖店"), strings.Contains(s, "jinritemai"):
		return "抖音商城"
	case strings.Contains(s, "小红书"), strings.Contains(s, "xiaohongshu"), strings.Contains(s, "xhslink"), strings.Contains(s, "xhsdiscover"), strings.Contains(s, "xhs"):
		return "小红书"
	case strings.Contains(s, "微店"), strings.Contains(s, "weidian"), strings.Contains(s, "youshop10"):
		return "微店"
	case strings.Contains(s, "亚马逊"), strings.Contains(s, "amazon"):
		return "亚马逊"
	default:
		if p != "" && p != "其他" && len([]rune(p)) <= 8 {
			return p
		}
		return "其他"
	}
}
