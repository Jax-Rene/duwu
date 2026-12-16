package config

import (
	"os"
	"path/filepath"
)

// Config holds runtime settings for the self-hosted Guiwu server.
type Config struct {
	Addr      string
	DataDir   string
	DBPath    string
	UploadDir string
	APIToken  string
}

func Load() Config {
	addr := envOr("GUIWU_ADDR", ":8080")
	dataDir := envOr("GUIWU_DATA_DIR", "./data")
	dbPath := envOr("GUIWU_DB_PATH", filepath.Join(dataDir, "guiwu.db"))
	uploadDir := envOr("GUIWU_UPLOAD_DIR", filepath.Join(dataDir, "uploads"))
	token := os.Getenv("GUIWU_API_TOKEN")

	return Config{
		Addr:      addr,
		DataDir:   dataDir,
		DBPath:    dbPath,
		UploadDir: uploadDir,
		APIToken:  token,
	}
}

func envOr(key, fallback string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return fallback
}
