package config

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unicode"
)

// DefaultComposePlaceholderToken is the legacy sample token previously shipped in docker-compose.yml.
const DefaultComposePlaceholderToken = "change-me-to-a-strong-token"

var (
	ErrEmptyAPIToken       = errors.New("DUWU_API_TOKEN is required")
	ErrWhitespaceAPIToken  = errors.New("DUWU_API_TOKEN must not contain whitespace")
	ErrPlaceholderAPIToken = errors.New("DUWU_API_TOKEN must not use the default placeholder value")
)

// Config holds runtime settings for the self-hosted Duwu server.
type Config struct {
	Addr           string
	DataDir        string
	DBPath         string
	UploadDir      string
	APIToken       string
	PublicUploads  bool
	PriceCheckTick time.Duration
}

func Load() Config {
	addr := envOr("DUWU_ADDR", ":8080")
	dataDir := envOr("DUWU_DATA_DIR", "./data")
	dbPath := envOr("DUWU_DB_PATH", filepath.Join(dataDir, "duwu.db"))
	uploadDir := envOr("DUWU_UPLOAD_DIR", filepath.Join(dataDir, "uploads"))
	token := os.Getenv("DUWU_API_TOKEN")
	publicUploads := isExplicitTrue(os.Getenv("DUWU_PUBLIC_UPLOADS"))
	priceCheckTick := parsePriceCheckTick(os.Getenv("DUWU_PRICE_CHECK_INTERVAL"))

	return Config{
		Addr:           addr,
		DataDir:        dataDir,
		DBPath:         dbPath,
		UploadDir:      uploadDir,
		APIToken:       token,
		PublicUploads:  publicUploads,
		PriceCheckTick: priceCheckTick,
	}
}

func parsePriceCheckTick(raw string) time.Duration {
	v := strings.TrimSpace(strings.ToLower(raw))
	if v == "" {
		return time.Hour
	}
	if v == "0" || v == "off" || v == "false" || v == "disabled" {
		return 0
	}
	if d, err := time.ParseDuration(v); err == nil && d > 0 {
		return d
	}
	return time.Hour
}

// ValidateAPIToken ensures a configured token is non-empty, contains no whitespace,
// and does not use the legacy Compose placeholder.
func ValidateAPIToken(token string) error {
	if token == "" {
		return ErrEmptyAPIToken
	}
	if strings.IndexFunc(token, unicode.IsSpace) >= 0 {
		return ErrWhitespaceAPIToken
	}
	if strings.EqualFold(token, DefaultComposePlaceholderToken) || strings.EqualFold(token, "dev-token") {
		return ErrPlaceholderAPIToken
	}
	return nil
}

// Validate verifies that runtime auth settings are safe for server startup.
func (c Config) Validate() error {
	return ValidateAPIToken(c.APIToken)
}

func isExplicitTrue(raw string) bool {
	return strings.EqualFold(strings.TrimSpace(raw), "true")
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
