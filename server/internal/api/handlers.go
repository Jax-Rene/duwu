package api

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/csv"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/duwu/server/internal/ai"
	"github.com/duwu/server/internal/model"
	"github.com/duwu/server/internal/repository"
)

type Handler struct {
	store     *repository.Store
	uploadDir string
	aiSvc     *ai.Service
}

func NewHandler(store *repository.Store, dataDir, uploadDir string) *Handler {
	_ = os.MkdirAll(uploadDir, 0o755)
	return &Handler{
		store:     store,
		uploadDir: uploadDir,
		aiSvc:     ai.NewService(dataDir, uploadDir),
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func writeError(w http.ResponseWriter, status int, msg string) {
	writeJSON(w, status, map[string]string{"error": msg})
}

func (h *Handler) Health(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok", "service": "duwud"})
}

func (h *Handler) GetSnapshot(w http.ResponseWriter, r *http.Request) {
	snap, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, snap)
}

func (h *Handler) ListItems(w http.ResponseWriter, r *http.Request) {
	items, err := h.store.ListItems(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, items)
}

func (h *Handler) CreateOrUpdateItem(w http.ResponseWriter, r *http.Request) {
	var body model.AssetItem
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Name) == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}
	if id := r.PathValue("id"); id != "" {
		body.ID = id
	}
	saved, err := h.store.UpsertItem(r.Context(), body)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	code := http.StatusOK
	if r.Method == http.MethodPost {
		code = http.StatusCreated
	}
	writeJSON(w, code, saved)
}

func (h *Handler) AddExtra(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body model.ItemExtra
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Name) == "" || body.Amount <= 0 {
		writeError(w, http.StatusBadRequest, "valid name and positive amount required")
		return
	}
	updated, err := h.store.AddExtra(r.Context(), id, body)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "item not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (h *Handler) UpdateExtra(w http.ResponseWriter, r *http.Request) {
	itemID := r.PathValue("id")
	extraID := r.PathValue("extraId")
	var body model.ItemExtra
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	body.ID = extraID
	if strings.TrimSpace(body.Name) == "" || body.Amount <= 0 {
		writeError(w, http.StatusBadRequest, "valid name and positive amount required")
		return
	}
	updated, err := h.store.UpdateExtra(r.Context(), itemID, body)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "extra not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (h *Handler) DeleteExtra(w http.ResponseWriter, r *http.Request) {
	itemID := r.PathValue("id")
	extraID := r.PathValue("extraId")
	updated, err := h.store.DeleteExtra(r.Context(), itemID, extraID)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "extra not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

// ---- Space Management ----

func (h *Handler) RenameSpace(w http.ResponseWriter, r *http.Request) {
	var body struct {
		OldRoom      string `json:"oldRoom"`
		NewRoom      string `json:"newRoom"`
		OldContainer string `json:"oldContainer"`
		NewContainer string `json:"newContainer"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	affected, err := h.store.RenameSpace(r.Context(), body.OldRoom, body.NewRoom, body.OldContainer, body.NewContainer)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"updated": affected})
}

func (h *Handler) MoveItems(w http.ResponseWriter, r *http.Request) {
	var body struct {
		ItemIDs   []string `json:"itemIds"`
		Room      string   `json:"room"`
		Container string   `json:"container"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	affected, err := h.store.MoveItems(r.Context(), body.ItemIDs, body.Room, body.Container)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"updated": affected})
}

func (h *Handler) RetireItem(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body struct {
		Recovered   float64 `json:"recovered"`
		Reason      string  `json:"reason"`
		RetiredDate string  `json:"retiredDate"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	updated, err := h.store.RetireItem(r.Context(), id, body.Recovered, body.Reason, body.RetiredDate)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "item not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (h *Handler) DeleteItem(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	err := h.store.DeleteItem(r.Context(), id)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "item not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// ---- Wishes ----

func (h *Handler) UpsertWish(w http.ResponseWriter, r *http.Request) {
	var body model.WishItem
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Name) == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}
	if id := r.PathValue("id"); id != "" {
		body.ID = id
	}
	saved, err := h.store.UpsertWish(r.Context(), body)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, saved)
}

func (h *Handler) UpdateWishStatus(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	var body struct {
		Status model.WishStatus `json:"status"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if body.Status != model.WishWaiting && body.Status != model.WishBought && body.Status != model.WishAbandoned {
		writeError(w, http.StatusBadRequest, "invalid wish status")
		return
	}
	err := h.store.UpdateWishStatus(r.Context(), id, body.Status)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "wish not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Handler) DeleteWish(w http.ResponseWriter, r *http.Request) {
	id := r.PathValue("id")
	err := h.store.DeleteWish(r.Context(), id)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "wish not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// ---- Backup Import/Export ----

func (h *Handler) ImportBackup(w http.ResponseWriter, r *http.Request) {
	var snap model.Snapshot
	if err := json.NewDecoder(io.LimitReader(r.Body, 10<<20)).Decode(&snap); err != nil {
		writeError(w, http.StatusBadRequest, "invalid backup json")
		return
	}
	if err := h.store.ImportSnapshot(r.Context(), snap); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	out, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, out)
}

func (h *Handler) ExportCSV(w http.ResponseWriter, r *http.Request) {
	items, err := h.store.ListItems(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	includeHidden := r.URL.Query().Get("includeHidden") == "1" || r.URL.Query().Get("includeHidden") == "true"
	filename := fmt.Sprintf("duwu-items-%s.csv", time.Now().Format("20060102"))
	w.Header().Set("Content-Type", "text/csv; charset=utf-8")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, filename))
	// UTF-8 BOM for Excel compatibility
	_, _ = w.Write([]byte{0xEF, 0xBB, 0xBF})

	cw := csv.NewWriter(w)
	_ = cw.Write([]string{
		"ID", "名称", "品牌", "分类", "状态", "购入价", "附加费用", "退役回血",
		"购入日期", "房间", "具体位置", "保修截止", "购入渠道", "序列号",
		"保养周期(天)", "上次保养", "退役日期", "退役原因", "备注",
	})
	for _, it := range items {
		if it.Hidden && !includeHidden {
			continue
		}
		var extrasSum float64
		for _, ex := range it.Extras {
			extrasSum += ex.Amount
		}
		_ = cw.Write([]string{
			it.ID,
			it.Name,
			it.Brand,
			it.Category,
			string(it.Status),
			strconv.FormatFloat(it.Price, 'f', 2, 64),
			strconv.FormatFloat(extrasSum, 'f', 2, 64),
			strconv.FormatFloat(it.Recovered, 'f', 2, 64),
			it.PurchaseDate,
			it.Room,
			it.Container,
			it.WarrantyEnd,
			it.Channel,
			it.SerialNumber,
			strconv.Itoa(it.MaintenanceDays),
			it.LastMaintainedDate,
			it.RetiredDate,
			it.RetiredReason,
			it.Note,
		})
	}
	cw.Flush()
}

func (h *Handler) ExportBackupZip(w http.ResponseWriter, r *http.Request) {
	snap, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	snapBytes, err := json.MarshalIndent(snap, "", "  ")
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	refs, err := h.store.ReferencedUploadFiles(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}

	filename := fmt.Sprintf("duwu-backup-%s.zip", time.Now().Format("20060102"))
	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, filename))

	zw := zip.NewWriter(w)
	defer zw.Close()

	if f, err := zw.Create("snapshot.json"); err == nil {
		_, _ = f.Write(snapBytes)
	}

	for name := range refs {
		safe := filepath.Base(name)
		fullPath := filepath.Join(h.uploadDir, safe)
		data, err := os.ReadFile(fullPath)
		if err != nil {
			continue
		}
		if f, err := zw.Create("uploads/" + safe); err == nil {
			_, _ = f.Write(data)
		}
	}
}

func (h *Handler) ImportBackupZip(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(128 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "invalid multipart zip upload")
		return
	}
	file, _, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "missing file field")
		return
	}
	defer file.Close()

	raw, err := io.ReadAll(io.LimitReader(file, 128<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read zip failed")
		return
	}
	zr, err := zip.NewReader(bytes.NewReader(raw), int64(len(raw)))
	if err != nil {
		writeError(w, http.StatusBadRequest, "corrupt zip archive")
		return
	}

	var (
		hasSnap       bool
		snap          model.Snapshot
		restoredFiles int
	)

	for _, f := range zr.File {
		cleanName := filepath.ToSlash(filepath.Clean(f.Name))
		if strings.HasPrefix(cleanName, "..") || strings.HasPrefix(cleanName, "/") {
			continue
		}
		rc, err := f.Open()
		if err != nil {
			continue
		}
		data, readErr := io.ReadAll(io.LimitReader(rc, 20<<20))
		_ = rc.Close()
		if readErr != nil {
			continue
		}

		if cleanName == "snapshot.json" {
			if err := json.Unmarshal(data, &snap); err != nil {
				writeError(w, http.StatusBadRequest, "invalid snapshot.json in zip")
				return
			}
			hasSnap = true
		} else if strings.HasPrefix(cleanName, "uploads/") && !f.FileInfo().IsDir() {
			base := filepath.Base(cleanName)
			if base == "" || base == "." || base == ".." {
				continue
			}
			dst := filepath.Join(h.uploadDir, base)
			if err := os.WriteFile(dst, data, 0o644); err == nil {
				restoredFiles++
			}
		}
	}

	if !hasSnap {
		writeError(w, http.StatusBadRequest, "zip missing snapshot.json")
		return
	}
	if err := h.store.ImportSnapshot(r.Context(), snap); err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	out, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"snapshot":      out,
		"restoredFiles": restoredFiles,
	})
}

func (h *Handler) CleanupOrphanUploads(w http.ResponseWriter, r *http.Request) {
	refs, err := h.store.ReferencedUploadFiles(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	entries, err := os.ReadDir(h.uploadDir)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeJSON(w, http.StatusOK, map[string]any{
				"deletedCount":   0,
				"freedBytes":     0,
				"remainingCount": 0,
			})
			return
		}
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}

	var (
		deletedCount   int
		freedBytes     int64
		remainingCount int
	)
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		name := entry.Name()
		if refs[name] {
			remainingCount++
			continue
		}
		info, _ := entry.Info()
		fullPath := filepath.Join(h.uploadDir, name)
		if err := os.Remove(fullPath); err == nil {
			deletedCount++
			if info != nil {
				freedBytes += info.Size()
			}
		} else {
			remainingCount++
		}
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"deletedCount":   deletedCount,
		"freedBytes":     freedBytes,
		"remainingCount": remainingCount,
	})
}

// ---- Image Upload ----

func (h *Handler) UploadImage(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(12 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "multipart form too large or invalid")
		return
	}
	file, header, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "missing file field")
		return
	}
	defer file.Close()

	data, err := io.ReadAll(io.LimitReader(file, 10<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read upload failed")
		return
	}
	mime := http.DetectContentType(data)
	ext := ""
	switch mime {
	case "image/jpeg":
		ext = ".jpg"
	case "image/png":
		ext = ".png"
	case "image/webp":
		ext = ".webp"
	default:
		if strings.HasSuffix(strings.ToLower(header.Filename), ".webp") {
			ext = ".webp"
		} else {
			writeError(w, http.StatusUnsupportedMediaType, "only jpeg/png/webp images are supported")
			return
		}
	}

	sum := sha256.Sum256(data)
	filename := hex.EncodeToString(sum[:12]) + ext
	dst := filepath.Join(h.uploadDir, filename)
	if err := os.WriteFile(dst, data, 0o644); err != nil {
		writeError(w, http.StatusInternalServerError, "save upload failed")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{
		"url":      "/uploads/" + filename,
		"filename": filename,
	})
}
