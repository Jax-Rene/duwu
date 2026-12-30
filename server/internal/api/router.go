package api

import (
	"crypto/subtle"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/duwu/server/internal/config"
	"github.com/duwu/server/internal/web"
)

type RouterOptions struct {
	PublicUploads bool
}

var allowedUploadContentTypes = map[string]string{
	".jpg":  "image/jpeg",
	".jpeg": "image/jpeg",
	".png":  "image/png",
	".webp": "image/webp",
	".gif":  "image/gif",
	".bmp":  "image/bmp",
	".avif": "image/avif",
	".heic": "image/heic",
	".heif": "image/heif",
}

func NewRouter(h *Handler, apiToken, uploadDir string) http.Handler {
	return NewRouterWithOptions(h, apiToken, uploadDir, RouterOptions{})
}

func NewRouterWithOptions(h *Handler, apiToken, uploadDir string, opts RouterOptions) http.Handler {
	mux := http.NewServeMux()

	// Embedded lightweight self-hosted Web Console
	mux.Handle("GET /{$}", web.Handler())

	// Public health probe for Docker / Reverse Proxy
	mux.HandleFunc("GET /healthz", h.Health)

	// Public Android App self-update endpoints (proxied & cached from GitHub Releases)
	updater := NewUpdateProxy()
	mux.HandleFunc("GET /app-update/latest", updater.LatestJSON)
	mux.HandleFunc("GET /app-update/latest.apk", updater.LatestAPK)
	mux.HandleFunc("GET /app-update/download/{tag}/{file}", updater.DownloadAPK)

	// Uploaded product photos (flat image files only; directory indexes disabled)
	uploadsHandler := newUploadsHandler(uploadDir, opts.PublicUploads)
	if opts.PublicUploads {
		mux.Handle("GET /uploads", http.NotFoundHandler())
		mux.Handle("GET /uploads/", uploadsHandler)
	} else {
		mux.Handle("GET /uploads", tokenAuthMiddleware(apiToken, http.NotFoundHandler()))
		mux.Handle("GET /uploads/", tokenAuthMiddleware(apiToken, uploadsHandler))
	}

	// Authenticated API v1 routes
	apiMux := http.NewServeMux()
	apiMux.HandleFunc("GET /api/v1/snapshot", h.GetSnapshot)
	apiMux.HandleFunc("GET /api/v1/items", h.ListItems)
	apiMux.HandleFunc("POST /api/v1/items", h.CreateOrUpdateItem)
	apiMux.HandleFunc("PUT /api/v1/items/{id}", h.CreateOrUpdateItem)
	apiMux.HandleFunc("POST /api/v1/items/{id}/extras", h.AddExtra)
	apiMux.HandleFunc("PUT /api/v1/items/{id}/extras/{extraId}", h.UpdateExtra)
	apiMux.HandleFunc("DELETE /api/v1/items/{id}/extras/{extraId}", h.DeleteExtra)
	apiMux.HandleFunc("POST /api/v1/items/{id}/retire", h.RetireItem)
	apiMux.HandleFunc("DELETE /api/v1/items/{id}", h.DeleteItem)

	apiMux.HandleFunc("POST /api/v1/spaces/rename", h.RenameSpace)
	apiMux.HandleFunc("POST /api/v1/spaces/move", h.MoveItems)

	apiMux.HandleFunc("POST /api/v1/wishes", h.UpsertWish)
	apiMux.HandleFunc("POST /api/v1/wishes/price-check-all", h.CheckAllWishPrices)
	apiMux.HandleFunc("PUT /api/v1/wishes/{id}", h.UpsertWish)
	apiMux.HandleFunc("PATCH /api/v1/wishes/{id}/status", h.UpdateWishStatus)
	apiMux.HandleFunc("POST /api/v1/wishes/{id}/price-check", h.CheckWishPrice)
	apiMux.HandleFunc("POST /api/v1/wishes/{id}/price-records", h.AddWishPriceRecord)
	apiMux.HandleFunc("DELETE /api/v1/wishes/{id}/price-records/{recordId}", h.DeleteWishPriceRecord)
	apiMux.HandleFunc("DELETE /api/v1/wishes/{id}", h.DeleteWish)

	apiMux.HandleFunc("POST /api/v1/uploads", h.UploadImage)
	apiMux.HandleFunc("GET /api/v1/ai/config", h.GetAIConfig)
	apiMux.HandleFunc("PUT /api/v1/ai/config", h.SaveAIConfig)
	apiMux.HandleFunc("POST /api/v1/ai/recognize", h.AIRecognizePhoto)
	apiMux.HandleFunc("POST /api/v1/ai/sticker", h.AIGenerateSticker)
	apiMux.HandleFunc("POST /api/v1/ai/parse-orders", h.AIParseOrders)
	apiMux.HandleFunc("POST /api/v1/ai/parse-link", h.AIParseLink)
	apiMux.HandleFunc("POST /api/v1/ai/resale-copy", h.AIGenerateResaleCopy)

	apiMux.HandleFunc("GET /api/v1/backup/export", h.GetSnapshot)
	apiMux.HandleFunc("GET /api/v1/backup/export-csv", h.ExportCSV)
	apiMux.HandleFunc("GET /api/v1/backup/export-zip", h.ExportBackupZip)
	apiMux.HandleFunc("POST /api/v1/backup/import", h.ImportBackup)
	apiMux.HandleFunc("POST /api/v1/backup/import-zip", h.ImportBackupZip)
	apiMux.HandleFunc("POST /api/v1/maintenance/cleanup-uploads", h.CleanupOrphanUploads)

	mux.Handle("/api/v1/", tokenAuthMiddleware(apiToken, apiMux))

	return corsMiddleware(mux)
}

func newUploadsHandler(uploadDir string, publicUploads bool) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")

		if !strings.HasPrefix(r.URL.Path, "/uploads/") {
			http.NotFound(w, r)
			return
		}
		name := strings.TrimPrefix(r.URL.Path, "/uploads/")
		if !isSafeUploadFilename(name) {
			http.NotFound(w, r)
			return
		}
		contentType, ok := allowedUploadContentTypes[strings.ToLower(filepath.Ext(name))]
		if !ok {
			http.NotFound(w, r)
			return
		}

		fullPath := filepath.Join(uploadDir, name)
		info, err := os.Lstat(fullPath)
		if err != nil || !info.Mode().IsRegular() {
			http.NotFound(w, r)
			return
		}

		servePath := fullPath
		serveName := name
		serveContentType := contentType
		if targetW := normalizeThumbWidth(r.URL.Query().Get("w")); targetW > 0 {
			if thumbPath, thumbMime, ok := resolveOrBuildThumbnail(uploadDir, name, targetW); ok {
				servePath = thumbPath
				serveName = filepath.Base(thumbPath)
				serveContentType = thumbMime
			}
		}

		f, err := os.Open(servePath)
		if err != nil {
			http.NotFound(w, r)
			return
		}
		defer f.Close()

		stat, err := f.Stat()
		if err != nil || !stat.Mode().IsRegular() {
			http.NotFound(w, r)
			return
		}

		w.Header().Set("Content-Type", serveContentType)
		if publicUploads {
			w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		} else {
			w.Header().Set("Cache-Control", "private, no-store")
			w.Header().Set("Vary", "Authorization")
		}
		http.ServeContent(w, r, serveName, stat.ModTime(), f)
	})
}

func isSafeUploadFilename(name string) bool {
	if name == "" || name == "." || name == ".." {
		return false
	}
	if strings.HasPrefix(name, ".") {
		return false
	}
	if strings.ContainsAny(name, "/\\\x00") {
		return false
	}
	return filepath.Base(name) == name
}

func tokenAuthMiddleware(token string, next http.Handler) http.Handler {
	tokenErr := config.ValidateAPIToken(token)

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("Vary", "Authorization")

		if tokenErr != nil {
			writeError(w, http.StatusUnauthorized, "api token is not configured")
			return
		}

		auth := r.Header.Get("Authorization")
		const prefix = "Bearer "
		if !strings.HasPrefix(auth, prefix) {
			writeError(w, http.StatusUnauthorized, "missing bearer token")
			return
		}
		given := strings.TrimPrefix(auth, prefix)
		if given == "" {
			writeError(w, http.StatusUnauthorized, "missing bearer token")
			return
		}
		if subtle.ConstantTimeCompare([]byte(given), []byte(token)) != 1 {
			writeError(w, http.StatusUnauthorized, "invalid api token")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func corsMiddleware(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Access-Control-Allow-Origin", "*")
		w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type")
		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		next.ServeHTTP(w, r)
	})
}
