package model

import "time"

type ItemStatus string

const (
	StatusActive  ItemStatus = "active"
	StatusIdle    ItemStatus = "idle"
	StatusRetired ItemStatus = "retired"
)

type WishStatus string

const (
	WishWaiting   WishStatus = "waiting"
	WishBought    WishStatus = "bought"
	WishAbandoned WishStatus = "abandoned"
)

type ItemExtra struct {
	ID     string  `json:"id"`
	ItemID string  `json:"itemId"`
	Name   string  `json:"name"`
	Amount float64 `json:"amount"`
	Date   string  `json:"date"` // YYYY-MM-DD
}

type AssetItem struct {
	ID                 string      `json:"id"`
	Name               string      `json:"name"`
	Brand              string      `json:"brand"`
	Category           string      `json:"category"`
	Price              float64     `json:"price"`
	PurchaseDate       string      `json:"purchaseDate"` // YYYY-MM-DD
	Status             ItemStatus  `json:"status"`
	Room               string      `json:"room"`
	Container          string      `json:"container"`
	WarrantyEnd        string      `json:"warrantyEnd,omitempty"` // YYYY-MM-DD or ""
	SerialNumber       string      `json:"serialNumber,omitempty"`
	Channel            string      `json:"channel,omitempty"`
	Note               string      `json:"note,omitempty"`
	ImageURL           string      `json:"imageUrl,omitempty"`
	ReceiptURLs        []string    `json:"receiptUrls,omitempty"`
	MaintenanceDays    int         `json:"maintenanceDays,omitempty"`
	LastMaintainedDate string      `json:"lastMaintainedDate,omitempty"`
	Recovered          float64     `json:"recovered"`
	RetiredDate        string      `json:"retiredDate,omitempty"`
	RetiredReason      string      `json:"retiredReason,omitempty"`
	Hidden             bool        `json:"hidden"`
	Extras             []ItemExtra `json:"extras"`
	CreatedAt          time.Time   `json:"createdAt"`
	UpdatedAt          time.Time   `json:"updatedAt"`
}

type WishPricePoint struct {
	ID         string  `json:"id"`
	WishID     string  `json:"wishId"`
	Price      float64 `json:"price"`
	Source     string  `json:"source"` // "initial" | "direct" | "webview" | "ai" | "manual"
	Note       string  `json:"note,omitempty"`
	RecordedAt string  `json:"recordedAt"` // RFC3339 UTC timestamp
}

type WishItem struct {
	ID                   string           `json:"id"`
	Name                 string           `json:"name"`
	Brand                string           `json:"brand"`
	Category             string           `json:"category"`
	Price                float64          `json:"price"`
	TargetPrice          float64          `json:"targetPrice,omitempty"`
	SourceURL            string           `json:"sourceUrl,omitempty"`
	MonitorEnabled       bool             `json:"monitorEnabled,omitempty"`
	MonitorIntervalHours int              `json:"monitorIntervalHours,omitempty"`
	LastCheckedAt        string           `json:"lastCheckedAt,omitempty"`
	LastCheckStatus      string           `json:"lastCheckStatus,omitempty"` // "" | "ok" | "ai_fallback" | "blocked" | "error"
	LastCheckMessage     string           `json:"lastCheckMessage,omitempty"`
	PriceHistory         []WishPricePoint `json:"priceHistory,omitempty"`
	CreatedDate          string           `json:"createdDate"` // YYYY-MM-DD
	CoolDays             int              `json:"coolDays"`
	Reason               string           `json:"reason"`
	ImageURL             string           `json:"imageUrl,omitempty"`
	Status               WishStatus       `json:"status"`
	UpdatedAt            time.Time        `json:"updatedAt"`
}

type Snapshot struct {
	ServerTime     time.Time   `json:"serverTime"`
	Items          []AssetItem `json:"items"`
	Wishes         []WishItem  `json:"wishes"`
	ArchivedWishes []WishItem  `json:"archivedWishes,omitempty"`
	SavedAmount    float64     `json:"savedAmount"`
	ResistedCount  int         `json:"resistedCount"`
}
