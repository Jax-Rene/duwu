package api_test

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/duwu/server/internal/api"
)

func makeTestJPEG(t *testing.T, w, h int) []byte {
	t.Helper()
	img := image.NewRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			img.Set(x, y, color.RGBA{
				R: uint8((x * 255) / w),
				G: uint8((y * 255) / h),
				B: 160,
				A: 255,
			})
		}
	}
	var buf bytes.Buffer
	if err := jpeg.Encode(&buf, img, &jpeg.Options{Quality: 92}); err != nil {
		t.Fatalf("encode jpeg: %v", err)
	}
	return buf.Bytes()
}

func makeTransparentPNG(t *testing.T, w, h int) []byte {
	t.Helper()
	img := image.NewNRGBA(image.Rect(0, 0, w, h))
	for y := 0; y < h; y++ {
		for x := 0; x < w; x++ {
			alpha := uint8(0)
			if x > w/4 && x < (3*w)/4 && y > h/4 && y < (3*h)/4 {
				alpha = 255
			}
			img.Set(x, y, color.NRGBA{R: 20, G: 120, B: 200, A: alpha})
		}
	}
	var buf bytes.Buffer
	if err := png.Encode(&buf, img); err != nil {
		t.Fatalf("encode png: %v", err)
	}
	return buf.Bytes()
}

func TestUploadsThumbnailsAndCleanup(t *testing.T) {
	const secret = "thumb-test-token"
	router, uploadDir := setupTestServerWithUploads(t, secret, api.RouterOptions{})

	largeJPEG := makeTestJPEG(t, 1200, 900)
	if err := os.WriteFile(filepath.Join(uploadDir, "sample_large.jpg"), largeJPEG, 0o644); err != nil {
		t.Fatalf("write sample_large.jpg: %v", err)
	}
	alphaPNG := makeTransparentPNG(t, 800, 600)
	if err := os.WriteFile(filepath.Join(uploadDir, "sample_alpha.png"), alphaPNG, 0o644); err != nil {
		t.Fatalf("write sample_alpha.png: %v", err)
	}
	smallJPEG := makeTestJPEG(t, 160, 120)
	if err := os.WriteFile(filepath.Join(uploadDir, "sample_small.jpg"), smallJPEG, 0o644); err != nil {
		t.Fatalf("write sample_small.jpg: %v", err)
	}

	get := func(path string) *httptest.ResponseRecorder {
		req := httptest.NewRequest(http.MethodGet, path, nil)
		req.Header.Set("Authorization", "Bearer "+secret)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		return rec
	}

	// 1. Large JPEG thumbnail snapped to 480px preserves private cache headers.
	rec := get("/uploads/sample_large.jpg?w=400")
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200, got %d", rec.Code)
	}
	if ct := rec.Header().Get("Content-Type"); ct != "image/jpeg" {
		t.Fatalf("expected image/jpeg, got %q", ct)
	}
	if cc := rec.Header().Get("Cache-Control"); cc != "private, no-store" {
		t.Fatalf("expected private, no-store, got %q", cc)
	}
	cfg, _, err := image.DecodeConfig(bytes.NewReader(rec.Body.Bytes()))
	if err != nil {
		t.Fatalf("decode thumb config: %v", err)
	}
	if cfg.Width != 480 || cfg.Height != 360 {
		t.Fatalf("expected 480x360 thumbnail, got %dx%d", cfg.Width, cfg.Height)
	}
	if len(rec.Body.Bytes()) >= len(largeJPEG) {
		t.Fatalf("expected thumbnail smaller than original (%d vs %d)", len(rec.Body.Bytes()), len(largeJPEG))
	}

	// 2. Cached thumbnail exists under .thumbs/ and is unreachable directly.
	cachedPath := filepath.Join(uploadDir, ".thumbs", "sample_large.jpg.w480.jpg")
	if _, err := os.Stat(cachedPath); err != nil {
		t.Fatalf("expected cached thumb file at %s: %v", cachedPath, err)
	}
	if direct := get("/uploads/.thumbs/sample_large.jpg.w480.jpg"); direct.Code != http.StatusNotFound {
		t.Fatalf("expected 404 for direct .thumbs access, got %d", direct.Code)
	}

	// 3. Transparent PNG keeps PNG format and alpha channel.
	pngRec := get("/uploads/sample_alpha.png?w=240")
	if pngRec.Code != http.StatusOK || pngRec.Header().Get("Content-Type") != "image/png" {
		t.Fatalf("expected 200 image/png for transparent png, got %d %q", pngRec.Code, pngRec.Header().Get("Content-Type"))
	}
	pngCfg, _, err := image.DecodeConfig(bytes.NewReader(pngRec.Body.Bytes()))
	if err != nil || pngCfg.Width != 240 || pngCfg.Height != 180 {
		t.Fatalf("expected 240x180 png thumb, got %dx%d err=%v", pngCfg.Width, pngCfg.Height, err)
	}

	// 4. Small image is not upscaled; invalid or oversized w serves original.
	smallRec := get("/uploads/sample_small.jpg?w=480")
	if smallRec.Code != http.StatusOK || !bytes.Equal(smallRec.Body.Bytes(), smallJPEG) {
		t.Fatalf("expected original bytes for small image")
	}
	hugeW := get("/uploads/sample_large.jpg?w=2000")
	if hugeW.Code != http.StatusOK || !bytes.Equal(hugeW.Body.Bytes(), largeJPEG) {
		t.Fatalf("expected original bytes for w>960")
	}

	// 5. CleanupOrphanUploads deletes both orphan uploads and their .thumbs entries.
	cleanReq := httptest.NewRequest(http.MethodPost, "/api/v1/maintenance/cleanup-uploads", nil)
	cleanReq.Header.Set("Authorization", "Bearer "+secret)
	cleanRec := httptest.NewRecorder()
	router.ServeHTTP(cleanRec, cleanReq)
	if cleanRec.Code != http.StatusOK {
		t.Fatalf("cleanup expected 200, got %d: %s", cleanRec.Code, cleanRec.Body.String())
	}
	if _, err := os.Stat(cachedPath); !os.IsNotExist(err) {
		t.Fatalf("expected orphan thumbnail to be deleted, err=%v", err)
	}
}
