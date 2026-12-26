package api

import (
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"strings"

	"github.com/duwu/server/internal/ai"
)

func (h *Handler) GetAIConfig(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, h.aiSvc.GetPublicConfig())
}

func (h *Handler) SaveAIConfig(w http.ResponseWriter, r *http.Request) {
	var body ai.Config
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	pub, err := h.aiSvc.SaveConfig(body)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, pub)
}

func (h *Handler) AIRecognizePhoto(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(14 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "multipart form too large or invalid")
		return
	}
	file, _, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "missing file field")
		return
	}
	defer file.Close()

	data, err := io.ReadAll(io.LimitReader(file, 12<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read image failed")
		return
	}
	mime := http.DetectContentType(data)
	if !strings.HasPrefix(mime, "image/") {
		writeError(w, http.StatusUnsupportedMediaType, "only image files are supported")
		return
	}

	res, err := h.aiSvc.RecognizeAndIllustrate(r.Context(), data, mime)
	if errors.Is(err, ai.ErrNotConfigured) {
		writeError(w, http.StatusPreconditionFailed, "尚未配置 Gemini API Key，请先在设置页填入")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (h *Handler) AIGenerateSticker(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Name     string `json:"name"`
		Brand    string `json:"brand"`
		Category string `json:"category"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Name) == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}

	url, modelUsed, err := h.aiSvc.GenerateStickerFromText(r.Context(), body.Name, body.Brand, body.Category)
	if errors.Is(err, ai.ErrNotConfigured) {
		writeError(w, http.StatusPreconditionFailed, "尚未配置 Gemini API Key，请先在设置页填入")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{
		"stickerUrl":     url,
		"imageModelUsed": modelUsed,
	})
}

func (h *Handler) AIParseOrders(w http.ResponseWriter, r *http.Request) {
	if err := r.ParseMultipartForm(14 << 20); err != nil {
		writeError(w, http.StatusBadRequest, "multipart form too large or invalid")
		return
	}
	file, _, err := r.FormFile("file")
	if err != nil {
		writeError(w, http.StatusBadRequest, "missing file field")
		return
	}
	defer file.Close()

	data, err := io.ReadAll(io.LimitReader(file, 14<<20))
	if err != nil {
		writeError(w, http.StatusBadRequest, "read image failed")
		return
	}
	mime := http.DetectContentType(data)
	if !strings.HasPrefix(mime, "image/") {
		writeError(w, http.StatusUnsupportedMediaType, "only image files are supported")
		return
	}

	res, err := h.aiSvc.ParseOrderScreenshot(r.Context(), data, mime)
	if errors.Is(err, ai.ErrNotConfigured) {
		writeError(w, http.StatusPreconditionFailed, "尚未配置 Gemini API Key，请先在设置页填入")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (h *Handler) AIParseLink(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Text            string              `json:"text"`
		GenerateSticker *bool               `json:"generateSticker"`
		PageContext     *ai.LinkPageContext `json:"pageContext,omitempty"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Text) == "" {
		writeError(w, http.StatusBadRequest, "text is required")
		return
	}
	genSticker := true
	if body.GenerateSticker != nil {
		genSticker = *body.GenerateSticker
	}

	res, err := h.aiSvc.ParseEcommerceLinkWithContext(r.Context(), body.Text, genSticker, body.PageContext)
	if errors.Is(err, ai.ErrNotConfigured) {
		writeError(w, http.StatusPreconditionFailed, "尚未配置 Gemini API Key，请先在设置页填入")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}

func (h *Handler) AIGenerateResaleCopy(w http.ResponseWriter, r *http.Request) {
	var body ai.ResaleRequest
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if strings.TrimSpace(body.Name) == "" {
		writeError(w, http.StatusBadRequest, "name is required")
		return
	}
	res, err := h.aiSvc.GenerateResaleCopy(r.Context(), body)
	if errors.Is(err, ai.ErrNotConfigured) {
		writeError(w, http.StatusPreconditionFailed, "尚未配置 Gemini API Key，请先在设置页填入")
		return
	}
	if err != nil {
		writeError(w, http.StatusBadGateway, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, res)
}
