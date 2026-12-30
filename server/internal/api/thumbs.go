package api

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"image/png"
	"math"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

const thumbSubDir = ".thumbs"

// normalizeThumbWidth snaps requested thumbnail width into 3 fixed buckets to
// prevent unbounded cache generation and returns 0 when original should be served.
func normalizeThumbWidth(raw string) int {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return 0
	}
	w, err := strconv.Atoi(raw)
	if err != nil || w <= 0 || w > 960 {
		return 0
	}
	switch {
	case w <= 240:
		return 240
	case w <= 480:
		return 480
	default:
		return 960
	}
}

func resolveOrBuildThumbnail(uploadDir, name string, targetW int) (string, string, bool) {
	if targetW <= 0 || !isSafeUploadFilename(name) {
		return "", "", false
	}
	ext := strings.ToLower(filepath.Ext(name))
	if ext != ".jpg" && ext != ".jpeg" && ext != ".png" {
		return "", "", false
	}

	origPath := filepath.Join(uploadDir, name)
	origInfo, err := os.Lstat(origPath)
	if err != nil || !origInfo.Mode().IsRegular() {
		return "", "", false
	}

	thumbDir := filepath.Join(uploadDir, thumbSubDir)
	jpgName := name + ".w" + strconv.Itoa(targetW) + ".jpg"
	pngName := name + ".w" + strconv.Itoa(targetW) + ".png"

	// Return cached thumbnail if present and fresh relative to the original file.
	for _, cand := range []struct {
		name string
		mime string
	}{
		{jpgName, "image/jpeg"},
		{pngName, "image/png"},
	} {
		p := filepath.Join(thumbDir, cand.name)
		if info, err := os.Lstat(p); err == nil && info.Mode().IsRegular() && !info.ModTime().Before(origInfo.ModTime()) {
			return p, cand.mime, true
		}
	}

	f, err := os.Open(origPath)
	if err != nil {
		return "", "", false
	}
	defer f.Close()

	src, _, err := image.Decode(f)
	if err != nil {
		return "", "", false
	}
	bounds := src.Bounds()
	srcW, srcH := bounds.Dx(), bounds.Dy()
	if srcW <= 0 || srcH <= 0 || srcW <= targetW {
		return "", "", false
	}

	dstH := int(math.Round(float64(srcH) * float64(targetW) / float64(srcW)))
	if dstH < 1 {
		dstH = 1
	}

	dst := resizeToNRGBA(src, targetW, dstH)
	keepAlpha := ext == ".png" && hasTransparency(dst)

	var (
		buf     bytes.Buffer
		outName string
		outMime string
	)
	if keepAlpha {
		if err := png.Encode(&buf, dst); err != nil {
			return "", "", false
		}
		outName = pngName
		outMime = "image/png"
	} else {
		if err := jpeg.Encode(&buf, dst, &jpeg.Options{Quality: 82}); err != nil {
			return "", "", false
		}
		outName = jpgName
		outMime = "image/jpeg"
	}

	if err := writeFileAtomic(thumbDir, outName, buf.Bytes()); err != nil {
		return "", "", false
	}
	return filepath.Join(thumbDir, outName), outMime, true
}

func hasTransparency(img *image.NRGBA) bool {
	pix := img.Pix
	for i := 3; i < len(pix); i += 4 {
		if pix[i] < 255 {
			return true
		}
	}
	return false
}

// resizeToNRGBA downscales src using area-averaged sampling (pure Go, no CGO)
// so downscaled thumbnails stay crisp without jagged aliasing.
func resizeToNRGBA(src image.Image, dstW, dstH int) *image.NRGBA {
	b := src.Bounds()
	srcW := b.Dx()
	srcH := b.Dy()
	dst := image.NewNRGBA(image.Rect(0, 0, dstW, dstH))

	// Convert source once to NRGBA for fast direct pixel reads.
	var srcNRGBA *image.NRGBA
	if n, ok := src.(*image.NRGBA); ok {
		srcNRGBA = n
	} else {
		srcNRGBA = image.NewNRGBA(image.Rect(0, 0, srcW, srcH))
		for y := 0; y < srcH; y++ {
			for x := 0; x < srcW; x++ {
				srcNRGBA.Set(x, y, color.NRGBAModel.Convert(src.At(b.Min.X+x, b.Min.Y+y)))
			}
		}
	}

	scaleX := float64(srcW) / float64(dstW)
	scaleY := float64(srcH) / float64(dstH)
	sPix := srcNRGBA.Pix
	sStride := srcNRGBA.Stride
	dPix := dst.Pix
	dStride := dst.Stride

	for dy := 0; dy < dstH; dy++ {
		sy0 := int(float64(dy) * scaleY)
		sy1 := int(math.Ceil(float64(dy+1) * scaleY))
		if sy1 <= sy0 {
			sy1 = sy0 + 1
		}
		if sy1 > srcH {
			sy1 = srcH
		}
		for dx := 0; dx < dstW; dx++ {
			sx0 := int(float64(dx) * scaleX)
			sx1 := int(math.Ceil(float64(dx+1) * scaleX))
			if sx1 <= sx0 {
				sx1 = sx0 + 1
			}
			if sx1 > srcW {
				sx1 = srcW
			}

			var sumR, sumG, sumB, sumA float64
			var count float64
			for sy := sy0; sy < sy1; sy++ {
				rowOff := sy * sStride
				for sx := sx0; sx < sx1; sx++ {
					off := rowOff + sx*4
					a := float64(sPix[off+3])
					sumR += float64(sPix[off]) * a
					sumG += float64(sPix[off+1]) * a
					sumB += float64(sPix[off+2]) * a
					sumA += a
					count++
				}
			}

			dOff := dy*dStride + dx*4
			if count == 0 || sumA == 0 {
				dPix[dOff] = 0
				dPix[dOff+1] = 0
				dPix[dOff+2] = 0
				dPix[dOff+3] = 0
				continue
			}
			dPix[dOff] = uint8(math.Min(255, math.Round(sumR/sumA)))
			dPix[dOff+1] = uint8(math.Min(255, math.Round(sumG/sumA)))
			dPix[dOff+2] = uint8(math.Min(255, math.Round(sumB/sumA)))
			dPix[dOff+3] = uint8(math.Min(255, math.Round(sumA/count)))
		}
	}
	return dst
}

func cleanupOrphanThumbnails(uploadDir string, refs map[string]bool) (int, int64) {
	thumbDir := filepath.Join(uploadDir, thumbSubDir)
	entries, err := os.ReadDir(thumbDir)
	if err != nil {
		return 0, 0
	}
	var deleted int
	var freed int64
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		name := entry.Name()
		orig := name
		if idx := strings.LastIndex(name, ".w"); idx > 0 {
			orig = name[:idx]
		}
		if refs[orig] {
			continue
		}
		info, _ := entry.Info()
		if err := os.Remove(filepath.Join(thumbDir, name)); err == nil {
			deleted++
			if info != nil {
				freed += info.Size()
			}
		}
	}
	return deleted, freed
}
