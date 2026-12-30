package api

import (
	"archive/zip"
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
	"sync"
	"sync/atomic"
	"time"

	"github.com/duwu/server/internal/ai"
	"github.com/duwu/server/internal/model"
	"github.com/duwu/server/internal/repository"
)

type Handler struct {
	// A restored photo becomes live just before its SQLite transaction. Cleanup
	// and other imports must never observe or remove it during that interval.
	uploadsMu         sync.Mutex
	priceCheckRunning atomic.Bool
	store             *repository.Store
	uploadDir         string
	aiSvc             *ai.Service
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
	if err := validateAssetItem(body, nil); err != nil {
		writeHandlerError(w, err)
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
	if err := validateExtraInput(body); err != nil {
		writeHandlerError(w, err)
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
	if err := validateExtraInput(body); err != nil {
		writeHandlerError(w, err)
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
	if err := validateNonNegativeAmount(body.Recovered, "退役回血金额"); err != nil {
		writeHandlerError(w, err)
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
	if err := validateWishItem(body, nil); err != nil {
		writeHandlerError(w, err)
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

const headerInsertOnly = "X-Duwu-Insert-Only"

func (h *Handler) ImportBackup(w http.ResponseWriter, r *http.Request) {
	if r.ContentLength > maxBackupSnapshotBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "备份 JSON 超过 10MB 限制，请精简备份后重试")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, maxBackupSnapshotBytes)
	raw, err := readBoundedBytes(r.Body, maxBackupSnapshotBytes, "备份 JSON 超过 10MB 限制，请精简备份后重试")
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	snap, err := parseAndValidateSnapshot(raw)
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	var importErr error
	if r.Header.Get(headerInsertOnly) == "1" {
		importErr = h.store.ImportSnapshotInsertOnly(r.Context(), snap)
	} else {
		importErr = h.store.ImportSnapshot(r.Context(), snap)
	}
	if importErr != nil {
		if errors.Is(importErr, repository.ErrImportConflict) {
			writeError(w, http.StatusConflict, "检测到相同 ID 的物品、心愿或附加费用冲突，已中止本次导入并回滚变更，请刷新后重试")
			return
		}
		writeError(w, http.StatusInternalServerError, "导入备份数据失败，已回滚本次变更")
		return
	}
	out, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "读取导入后的快照失败")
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
	refs := repository.SnapshotUploadFiles(snap)

	filename := fmt.Sprintf("duwu-backup-%s.zip", time.Now().Format("20060102"))
	w.Header().Set("Content-Type", "application/zip")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, filename))

	zw := zip.NewWriter(w)
	defer zw.Close()

	if f, err := zw.Create("snapshot.json"); err == nil {
		_, _ = f.Write(snapBytes)
	}

	seenRefs := make(map[string]struct{}, len(refs))
	for name := range refs {
		safe := filepath.Base(name)
		if !isSafeUploadFilename(safe) {
			continue
		}
		if _, ok := allowedUploadContentTypes[strings.ToLower(filepath.Ext(safe))]; !ok {
			continue
		}
		key := strings.ToLower(safe)
		if _, dup := seenRefs[key]; dup {
			continue
		}
		seenRefs[key] = struct{}{}
		fullPath := filepath.Join(h.uploadDir, safe)
		info, err := os.Lstat(fullPath)
		if err != nil || !info.Mode().IsRegular() {
			continue
		}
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
	part, err := openMultipartFilePart(w, r, "file", maxBackupZipRequestBytes, "备份压缩包请求超过 128MB 限制，请精简备份后重试")
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	defer part.Close()

	tmpZip, err := os.CreateTemp("", "duwu-backup-import-*.zip")
	if err != nil {
		writeError(w, http.StatusInternalServerError, "创建临时备份文件失败")
		return
	}
	tmpZipPath := tmpZip.Name()
	defer func() {
		_ = tmpZip.Close()
		_ = os.Remove(tmpZipPath)
	}()

	zipSize, err := io.Copy(tmpZip, io.LimitReader(part, maxBackupZipBytes+1))
	if err != nil {
		if isMaxBytesError(err) {
			writeError(w, http.StatusRequestEntityTooLarge, "备份压缩包超过 128MB 限制，请精简备份后重试")
			return
		}
		writeError(w, http.StatusBadRequest, "读取备份压缩包失败")
		return
	}
	if zipSize > maxBackupZipBytes {
		writeError(w, http.StatusRequestEntityTooLarge, "备份压缩包超过 128MB 限制，请精简备份后重试")
		return
	}

	zr, err := zip.NewReader(tmpZip, zipSize)
	if err != nil {
		writeError(w, http.StatusBadRequest, "备份压缩包已损坏或格式无效")
		return
	}

	snapFile, uploadFiles, err := inspectBackupZip(zr)
	if err != nil {
		writeHandlerError(w, err)
		return
	}

	snapRC, err := snapFile.Open()
	if err != nil {
		writeError(w, http.StatusBadRequest, "无法读取备份压缩包中的 snapshot.json")
		return
	}
	snapRaw, err := readBoundedBytes(snapRC, min(maxBackupSnapshotBytes, maxBackupTotalUncompressedBytes), "备份压缩包中的 snapshot.json 超过大小限制，请精简后重试")
	_ = snapRC.Close()
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	snap, err := parseAndValidateSnapshot(snapRaw)
	if err != nil {
		writeHandlerError(w, err)
		return
	}

	// Receive and validate the request before taking the filesystem lock.
	h.uploadsMu.Lock()
	defer h.uploadsMu.Unlock()
	var installedPaths []string
	rollbackFiles := func() {
		for _, p := range installedPaths {
			_ = os.Remove(p)
		}
	}

	if len(uploadFiles) > 0 {
		if err := os.MkdirAll(h.uploadDir, 0o755); err != nil {
			writeError(w, http.StatusInternalServerError, "准备上传目录失败")
			return
		}
		stageDir, err := os.MkdirTemp(h.uploadDir, ".import-stage-*")
		if err != nil {
			writeError(w, http.StatusInternalServerError, "创建备份暂存目录失败")
			return
		}
		defer os.RemoveAll(stageDir)

		staged, err := h.stageBackupUploads(stageDir, uploadFiles, int64(len(snapRaw)))
		if err != nil {
			writeHandlerError(w, err)
			return
		}

		for _, s := range staged {
			if s.identical {
				continue
			}
			installed, err := installStagedFile(s.stagePath, s.livePath, s.name)
			if err != nil {
				rollbackFiles()
				writeHandlerError(w, err)
				return
			}
			if installed {
				installedPaths = append(installedPaths, s.livePath)
			}
		}
	}

	if err := h.store.ImportSnapshot(r.Context(), snap); err != nil {
		rollbackFiles()
		writeError(w, http.StatusInternalServerError, "导入备份数据失败，已回滚本次变更")
		return
	}
	out, err := h.store.Snapshot(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"snapshot":      out,
		"restoredFiles": len(installedPaths),
	})
}

func (h *Handler) CleanupOrphanUploads(w http.ResponseWriter, r *http.Request) {
	h.uploadsMu.Lock()
	defer h.uploadsMu.Unlock()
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

	_, thumbFreed := cleanupOrphanThumbnails(h.uploadDir, refs)
	freedBytes += thumbFreed

	writeJSON(w, http.StatusOK, map[string]any{
		"deletedCount":   deletedCount,
		"freedBytes":     freedBytes,
		"remainingCount": remainingCount,
	})
}

// ---- Image Upload ----

func (h *Handler) UploadImage(w http.ResponseWriter, r *http.Request) {
	part, err := openMultipartFilePart(w, r, "file", maxUploadImageRequestBytes, "上传图片请求超过 10MB 限制，请压缩图片后重试")
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	defer part.Close()

	data, err := readBoundedBytes(part, maxUploadImageBytes, "上传图片超过 10MB 限制，请压缩图片后重试")
	if err != nil {
		writeHandlerError(w, err)
		return
	}
	if len(data) == 0 {
		writeError(w, http.StatusBadRequest, "上传图片内容为空")
		return
	}
	ext, ok := detectAllowedImageExt(data)
	if !ok {
		writeError(w, http.StatusUnsupportedMediaType, "仅支持上传 JPEG、PNG 或 WebP 格式的图片")
		return
	}

	sum := sha256.Sum256(data)
	filename := hex.EncodeToString(sum[:12]) + ext
	h.uploadsMu.Lock()
	err = writeFileAtomic(h.uploadDir, filename, data)
	h.uploadsMu.Unlock()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "保存上传图片失败")
		return
	}
	writeJSON(w, http.StatusCreated, map[string]string{
		"url":      "/uploads/" + filename,
		"filename": filename,
	})
}
