package api

import (
	"archive/zip"
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"mime/multipart"
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/duwu/server/internal/model"
)

var (
	maxUploadImageBytes             int64 = 10 << 20
	maxUploadImageRequestBytes      int64 = maxUploadImageBytes + (1 << 20)
	maxBackupSnapshotBytes          int64 = 10 << 20
	maxBackupZipBytes               int64 = 128 << 20
	maxBackupZipRequestBytes        int64 = maxBackupZipBytes + (1 << 20)
	maxBackupZipEntries                   = 2000
	maxBackupUploadFileBytes        int64 = 20 << 20
	maxBackupTotalUncompressedBytes int64 = 256 << 20
)

var allowedUploadedImageExts = map[string]string{
	"image/jpeg": ".jpg",
	"image/png":  ".png",
	"image/webp": ".webp",
}

type httpError struct {
	status int
	msg    string
}

func (e *httpError) Error() string { return e.msg }

func apiErr(status int, msg string) error { return &httpError{status: status, msg: msg} }

func writeHandlerError(w http.ResponseWriter, err error) {
	var he *httpError
	if errors.As(err, &he) {
		writeError(w, he.status, he.msg)
		return
	}
	writeError(w, http.StatusInternalServerError, "服务器内部错误")
}

func isMaxBytesError(err error) bool {
	var maxErr *http.MaxBytesError
	return errors.As(err, &maxErr)
}

func openMultipartFilePart(w http.ResponseWriter, r *http.Request, field string, maxReqBytes int64, tooLargeMsg string) (*multipart.Part, error) {
	if r.ContentLength > maxReqBytes {
		return nil, apiErr(http.StatusRequestEntityTooLarge, tooLargeMsg)
	}
	r.Body = http.MaxBytesReader(w, r.Body, maxReqBytes)
	mr, err := r.MultipartReader()
	if err != nil {
		if isMaxBytesError(err) {
			return nil, apiErr(http.StatusRequestEntityTooLarge, tooLargeMsg)
		}
		return nil, apiErr(http.StatusBadRequest, "无效的 multipart 上传请求")
	}
	for {
		part, err := mr.NextPart()
		if errors.Is(err, io.EOF) {
			return nil, apiErr(http.StatusBadRequest, "缺少上传文件字段 file")
		}
		if err != nil {
			if isMaxBytesError(err) {
				return nil, apiErr(http.StatusRequestEntityTooLarge, tooLargeMsg)
			}
			return nil, apiErr(http.StatusBadRequest, "解析 multipart 上传数据失败")
		}
		if part.FormName() == field {
			return part, nil
		}
		_ = part.Close()
	}
}

func readBoundedBytes(r io.Reader, maxBytes int64, tooLargeMsg string) ([]byte, error) {
	data, err := io.ReadAll(io.LimitReader(r, maxBytes+1))
	if err != nil {
		if isMaxBytesError(err) {
			return nil, apiErr(http.StatusRequestEntityTooLarge, tooLargeMsg)
		}
		return nil, apiErr(http.StatusBadRequest, "读取上传数据失败")
	}
	if int64(len(data)) > maxBytes {
		return nil, apiErr(http.StatusRequestEntityTooLarge, tooLargeMsg)
	}
	return data, nil
}

// detectAllowedImageExt accepts only JPEG, PNG, and WebP from sniffed bytes.
func detectAllowedImageExt(data []byte) (string, bool) {
	ext, ok := allowedUploadedImageExts[http.DetectContentType(data)]
	return ext, ok
}

func writeFileAtomic(dir, name string, data []byte) error {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".upload-*")
	if err != nil {
		return err
	}
	tmpPath := tmp.Name()
	if _, err = tmp.Write(data); err == nil {
		err = tmp.Chmod(0o644)
	}
	if closeErr := tmp.Close(); err == nil {
		err = closeErr
	}
	if err == nil {
		err = os.Rename(tmpPath, filepath.Join(dir, name))
	}
	if err != nil {
		_ = os.Remove(tmpPath)
	}
	return err
}

func validateNonNegativeAmount(v float64, label string) error {
	if math.IsNaN(v) || math.IsInf(v, 0) {
		return apiErr(http.StatusBadRequest, label+"必须是有效数字")
	}
	if v < 0 {
		return apiErr(http.StatusBadRequest, label+"不能为负数")
	}
	return nil
}

func validatePositiveAmount(v float64, label string) error {
	if err := validateNonNegativeAmount(v, label); err != nil {
		return err
	}
	if v <= 0 {
		return apiErr(http.StatusBadRequest, label+"必须大于 0")
	}
	return nil
}

func validateNonNegativeInt(v int, label string) error {
	if v < 0 {
		return apiErr(http.StatusBadRequest, label+"不能为负数")
	}
	return nil
}

// validateAssetItem enforces consistent item bounds across single-item writes
// and backup imports while preserving legacy zero defaults.
func validateAssetItem(it model.AssetItem, seenExtras map[string]struct{}) error {
	if strings.TrimSpace(it.Name) == "" {
		return apiErr(http.StatusBadRequest, "物品名称不能为空")
	}
	if it.Status != "" && it.Status != model.StatusActive && it.Status != model.StatusIdle && it.Status != model.StatusRetired {
		return apiErr(http.StatusBadRequest, "无效的物品状态")
	}
	if err := validateNonNegativeAmount(it.Price, "物品购入价"); err != nil {
		return err
	}
	if err := validateNonNegativeAmount(it.Recovered, "退役回血金额"); err != nil {
		return err
	}
	if err := validateNonNegativeInt(it.MaintenanceDays, "保养周期"); err != nil {
		return err
	}
	if seenExtras == nil && len(it.Extras) > 0 {
		seenExtras = make(map[string]struct{}, len(it.Extras))
	}
	for _, ex := range it.Extras {
		if err := validateNonNegativeAmount(ex.Amount, "附加支出金额"); err != nil {
			return err
		}
		if ex.ID != "" {
			if _, dup := seenExtras[ex.ID]; dup {
				return apiErr(http.StatusConflict, "检测到重复的附加支出 ID 冲突")
			}
			seenExtras[ex.ID] = struct{}{}
		}
	}
	return nil
}

// validateWishItem enforces consistent wish bounds while allowing zero price
// and legacy zero coolDays (defaulted to 14 on persistence).
func validateWishItem(w model.WishItem, seenPricePoints map[string]struct{}) error {
	if strings.TrimSpace(w.Name) == "" {
		return apiErr(http.StatusBadRequest, "心愿名称不能为空")
	}
	if w.Status != "" && w.Status != model.WishWaiting && w.Status != model.WishBought && w.Status != model.WishAbandoned {
		return apiErr(http.StatusBadRequest, "无效的心愿状态")
	}
	if err := validateNonNegativeAmount(w.Price, "心愿价格"); err != nil {
		return err
	}
	if err := validateNonNegativeAmount(w.TargetPrice, "心理目标价位"); err != nil {
		return err
	}
	if err := validateNonNegativeInt(w.CoolDays, "冷静期天数"); err != nil {
		return err
	}
	if err := validateNonNegativeInt(w.MonitorIntervalHours, "监控间隔小时数"); err != nil {
		return err
	}
	if seenPricePoints == nil && len(w.PriceHistory) > 0 {
		seenPricePoints = make(map[string]struct{}, len(w.PriceHistory))
	}
	for _, pt := range w.PriceHistory {
		if err := validateNonNegativeAmount(pt.Price, "心愿价格记录"); err != nil {
			return err
		}
		if pt.ID != "" {
			if _, dup := seenPricePoints[pt.ID]; dup {
				return apiErr(http.StatusConflict, "检测到重复的心愿价格记录 ID 冲突")
			}
			seenPricePoints[pt.ID] = struct{}{}
		}
	}
	return nil
}

func validateExtraInput(ex model.ItemExtra) error {
	if strings.TrimSpace(ex.Name) == "" {
		return apiErr(http.StatusBadRequest, "附加支出名称不能为空")
	}
	return validatePositiveAmount(ex.Amount, "附加支出金额")
}

func parseAndValidateSnapshot(raw []byte) (model.Snapshot, error) {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照必须是有效的 JSON 对象")
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal(trimmed, &fields); err != nil {
		return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照 JSON 格式无效")
	}
	if fields["items"] == nil && fields["wishes"] == nil && fields["archivedWishes"] == nil && fields["serverTime"] == nil {
		return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照缺少有效的备份字段")
	}
	var snap model.Snapshot
	if err := json.Unmarshal(trimmed, &snap); err != nil {
		return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照内容解析失败")
	}
	if err := validateNonNegativeAmount(snap.SavedAmount, "累计省下金额"); err != nil {
		return model.Snapshot{}, err
	}
	if err := validateNonNegativeInt(snap.ResistedCount, "拔草次数"); err != nil {
		return model.Snapshot{}, err
	}
	seenItems := make(map[string]struct{}, len(snap.Items))
	seenExtras := make(map[string]struct{})
	for _, it := range snap.Items {
		if it.ID != "" {
			if _, dup := seenItems[it.ID]; dup {
				return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照包含重复的物品 ID")
			}
			seenItems[it.ID] = struct{}{}
		}
		if err := validateAssetItem(it, seenExtras); err != nil {
			return model.Snapshot{}, err
		}
	}
	seenWishes := make(map[string]struct{}, len(snap.Wishes)+len(snap.ArchivedWishes))
	seenPricePoints := make(map[string]struct{})
	for _, list := range [][]model.WishItem{snap.Wishes, snap.ArchivedWishes} {
		for _, w := range list {
			if w.ID != "" {
				if _, dup := seenWishes[w.ID]; dup {
					return model.Snapshot{}, apiErr(http.StatusBadRequest, "备份快照包含重复的心愿 ID")
				}
				seenWishes[w.ID] = struct{}{}
			}
			if err := validateWishItem(w, seenPricePoints); err != nil {
				return model.Snapshot{}, err
			}
		}
	}
	return snap, nil
}

func inspectBackupZip(zr *zip.Reader) (*zip.File, []*zip.File, error) {
	if len(zr.File) > maxBackupZipEntries {
		return nil, nil, apiErr(http.StatusRequestEntityTooLarge, fmt.Sprintf("备份压缩包内文件数量超过 %d 个上限，请精简备份后重试", maxBackupZipEntries))
	}
	seen := make(map[string]struct{}, len(zr.File))
	var (
		snapFile      *zip.File
		uploadFiles   []*zip.File
		declaredTotal uint64
	)
	for _, f := range zr.File {
		if f.Name == "" || strings.HasPrefix(f.Name, "/") || strings.ContainsAny(f.Name, "\\\x00") || f.Mode()&os.ModeSymlink != 0 {
			return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包包含非法路径或符号链接")
		}
		key := strings.ToLower(f.Name)
		if _, dup := seen[key]; dup {
			return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包包含重复文件条目")
		}
		seen[key] = struct{}{}
		switch {
		case f.Name == "snapshot.json":
			if !f.FileInfo().Mode().IsRegular() {
				return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包中的 snapshot.json 类型无效")
			}
			if f.UncompressedSize64 > uint64(maxBackupSnapshotBytes) {
				return nil, nil, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包中的 snapshot.json 超过大小限制，请精简后重试")
			}
			snapFile = f
		case f.Name == "uploads/" && f.FileInfo().IsDir() && f.UncompressedSize64 == 0:
		case strings.HasPrefix(f.Name, "uploads/"):
			rel := strings.TrimPrefix(f.Name, "uploads/")
			if !f.FileInfo().Mode().IsRegular() || !isSafeUploadFilename(rel) {
				return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包包含非法上传文件路径")
			}
			if _, ok := allowedUploadContentTypes[strings.ToLower(filepath.Ext(rel))]; !ok {
				return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包包含不支持的上传文件扩展名")
			}
			if f.UncompressedSize64 > uint64(maxBackupUploadFileBytes) {
				return nil, nil, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包中单个上传文件超过大小限制，请压缩后重试")
			}
			uploadFiles = append(uploadFiles, f)
		default:
			return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包包含未授权的文件路径")
		}
		if f.UncompressedSize64 > uint64(maxBackupTotalUncompressedBytes) || declaredTotal > uint64(maxBackupTotalUncompressedBytes)-f.UncompressedSize64 {
			return nil, nil, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包解压后总大小超过限制，请精简备份后重试")
		}
		declaredTotal += f.UncompressedSize64
	}
	if snapFile == nil {
		return nil, nil, apiErr(http.StatusBadRequest, "备份压缩包缺少 snapshot.json")
	}
	return snapFile, uploadFiles, nil
}

type stagedUpload struct {
	name, stagePath, livePath string
	identical                 bool
}

func (h *Handler) stageBackupUploads(stageDir string, files []*zip.File, totalUncompressed int64) ([]stagedUpload, error) {
	staged := make([]stagedUpload, 0, len(files))
	for _, f := range files {
		rel := strings.TrimPrefix(f.Name, "uploads/")
		stagePath, livePath := filepath.Join(stageDir, rel), filepath.Join(h.uploadDir, rel)
		n, err := extractZipFileBounded(f, stagePath, maxBackupUploadFileBytes, maxBackupTotalUncompressedBytes-totalUncompressed)
		if err != nil {
			return nil, err
		}
		totalUncompressed += n
		identical, err := checkExistingUpload(livePath, stagePath, n, rel)
		if err != nil {
			return nil, err
		}
		staged = append(staged, stagedUpload{name: rel, stagePath: stagePath, livePath: livePath, identical: identical})
	}
	return staged, nil
}

func extractZipFileBounded(f *zip.File, dstPath string, maxFileBytes, remainingTotal int64) (int64, error) {
	limit := min(maxFileBytes, remainingTotal)
	if limit < 0 {
		return 0, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包解压后总大小超过限制，请精简备份后重试")
	}
	rc, err := f.Open()
	if err != nil {
		return 0, apiErr(http.StatusBadRequest, "无法读取备份压缩包内的文件")
	}
	defer rc.Close()

	out, err := os.OpenFile(dstPath, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
	if err != nil {
		return 0, err
	}
	n, copyErr := io.Copy(out, io.LimitReader(rc, limit+1))
	closeErr := out.Close()
	if copyErr != nil || closeErr != nil || n > maxFileBytes || n > remainingTotal {
		_ = os.Remove(dstPath)
		if copyErr != nil {
			return 0, apiErr(http.StatusBadRequest, "解压备份文件失败，压缩包可能已损坏")
		}
		if closeErr != nil {
			return 0, closeErr
		}
		if n > maxFileBytes {
			return 0, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包中单个上传文件超过大小限制，请压缩后重试")
		}
		return 0, apiErr(http.StatusRequestEntityTooLarge, "备份压缩包解压后总大小超过限制，请精简备份后重试")
	}
	return n, nil
}

func checkExistingUpload(livePath, stagePath string, stagedSize int64, rel string) (bool, error) {
	info, err := os.Lstat(livePath)
	if errors.Is(err, os.ErrNotExist) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if !info.Mode().IsRegular() {
		return false, apiErr(http.StatusConflict, fmt.Sprintf("目标路径 %s 已存在非常规文件，已拒绝覆盖", rel))
	}
	if stagedSize >= 0 && info.Size() != stagedSize {
		return false, apiErr(http.StatusConflict, fmt.Sprintf("图片 %s 已存在且内容与备份不一致，已中止导入以避免覆盖原文件", rel))
	}
	same, err := filesEqual(livePath, stagePath)
	if err != nil {
		return false, err
	}
	if !same {
		return false, apiErr(http.StatusConflict, fmt.Sprintf("图片 %s 已存在且内容与备份不一致，已中止导入以避免覆盖原文件", rel))
	}
	return true, nil
}

func installStagedFile(stagePath, livePath, rel string) (bool, error) {
	if err := os.Link(stagePath, livePath); err == nil {
		return true, nil
	} else if errors.Is(err, os.ErrExist) {
		_, checkErr := checkExistingUpload(livePath, stagePath, -1, rel)
		return false, checkErr
	}
	// Fallback when hard links are unsupported by the underlying filesystem.
	dst, err := os.OpenFile(livePath, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0o644)
	if err != nil {
		if errors.Is(err, os.ErrExist) {
			_, checkErr := checkExistingUpload(livePath, stagePath, -1, rel)
			return false, checkErr
		}
		return false, err
	}
	src, err := os.Open(stagePath)
	if err != nil {
		_ = dst.Close()
		_ = os.Remove(livePath)
		return false, err
	}
	_, copyErr := io.Copy(dst, src)
	if err = errors.Join(copyErr, dst.Close(), src.Close()); err != nil {
		_ = os.Remove(livePath)
		return false, err
	}
	return true, nil
}

func filesEqual(pathA, pathB string) (bool, error) {
	fa, err := os.Open(pathA)
	if err != nil {
		return false, err
	}
	defer fa.Close()
	fb, err := os.Open(pathB)
	if err != nil {
		return false, err
	}
	defer fb.Close()

	bufA, bufB := make([]byte, 32*1024), make([]byte, 32*1024)
	for {
		na, errA := io.ReadFull(fa, bufA)
		nb, errB := io.ReadFull(fb, bufB)
		eofA := errors.Is(errA, io.EOF) || errors.Is(errA, io.ErrUnexpectedEOF)
		eofB := errors.Is(errB, io.EOF) || errors.Is(errB, io.ErrUnexpectedEOF)
		if errA != nil && !eofA {
			return false, errA
		}
		if errB != nil && !eofB {
			return false, errB
		}
		if na != nb || !bytes.Equal(bufA[:na], bufB[:nb]) {
			return false, nil
		}
		if eofA || eofB {
			return eofA && eofB, nil
		}
	}
}
