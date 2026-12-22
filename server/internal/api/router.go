package api

import (
	"crypto/subtle"
	"net/http"
	"strings"

	"github.com/duwu/server/internal/web"
)

type RouterOptions struct {
	PublicUploads bool
}

func NewRouter(h *Handler, apiToken, uploadDir string) http.Handler {
	return NewRouterWithOptions(h, apiToken, uploadDir, RouterOptions{PublicUploads: true})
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

	// Static uploaded product photos (immutable content-addressed filenames)
	fileServer := http.FileServer(http.Dir(uploadDir))
	uploadsHandler := http.StripPrefix("/uploads/", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if opts.PublicUploads {
			w.Header().Set("Cache-Control", "public, max-age=31536000, immutable")
		} else {
			w.Header().Set("Cache-Control", "private, max-age=31536000, immutable")
		}
		fileServer.ServeHTTP(w, r)
	}))
	if opts.PublicUploads || apiToken == "" {
		mux.Handle("GET /uploads/", uploadsHandler)
	} else {
		mux.Handle("GET /uploads/", tokenAuthMiddleware(apiToken, true, uploadsHandler))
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
	apiMux.HandleFunc("PUT /api/v1/wishes/{id}", h.UpsertWish)
	apiMux.HandleFunc("PATCH /api/v1/wishes/{id}/status", h.UpdateWishStatus)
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

	mux.Handle("/api/v1/", tokenAuthMiddleware(apiToken, false, apiMux))

	return corsMiddleware(mux)
}

func tokenAuthMiddleware(token string, allowQuery bool, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if token == "" {
			next.ServeHTTP(w, r)
			return
		}
		var given string
		auth := r.Header.Get("Authorization")
		const prefix = "Bearer "
		if strings.HasPrefix(auth, prefix) {
			given = strings.TrimPrefix(auth, prefix)
		} else if allowQuery {
			given = r.URL.Query().Get("token")
		}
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
