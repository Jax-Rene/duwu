package config

import (
	"os"
	"path/filepath"
)

// Config holds runtime settings for the self-hosted Duwu server.
type Config struct {
	Addr      string
	DataDir   string
	DBPath    string
	UploadDir string
	APIToken  string
}

func Load() Config {
	addr := envOr("DUWU_ADDR", ":8080")
	dataDir := envOr("DUWU_DATA_DIR", "./data")
	dbPath := envOr("DUWU_DB_PATH", filepath.Join(dataDir, "duwu.db"))
	uploadDir := envOr("DUWU_UPLOAD_DIR", filepath.Join(dataDir, "uploads"))
	token := os.Getenv("DUWU_API_TOKEN")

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
