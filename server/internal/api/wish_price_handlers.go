package api

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/duwu/server/internal/ai"
	"github.com/duwu/server/internal/model"
	"github.com/duwu/server/internal/repository"
)

var (
	reWishURL           = regexp.MustCompile(`https?://[^\s\x{4e00}-\x{9fff}「」【】<>"]+`)
	allowedPriceSources = map[string]bool{
		"initial": true,
		"direct":  true,
		"webview": true,
		"ai":      true,
		"manual":  true,
	}
)

func resolveWishSourceURL(w model.WishItem) string {
	if u := strings.TrimSpace(w.SourceURL); u != "" {
		return u
	}
	if m := reWishURL.FindString(w.Reason); m != "" {
		return strings.TrimRight(m, ".,;!?)]}'\"")
	}
	return ""
}

func normalizeWishPriceSource(raw string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	if allowedPriceSources[s] {
		return s
	}
	return "manual"
}

func (h *Handler) AddWishPriceRecord(w http.ResponseWriter, r *http.Request) {
	wishID := r.PathValue("id")
	var body struct {
		ID         string  `json:"id"`
		Price      float64 `json:"price"`
		Source     string  `json:"source"`
		Note       string  `json:"note"`
		RecordedAt string  `json:"recordedAt"`
	}
	if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body); err != nil {
		writeError(w, http.StatusBadRequest, "invalid json body")
		return
	}
	if err := validatePositiveAmount(body.Price, "心愿价格"); err != nil {
		writeHandlerError(w, err)
		return
	}
	pt := model.WishPricePoint{
		ID:         strings.TrimSpace(body.ID),
		WishID:     wishID,
		Price:      body.Price,
		Source:     normalizeWishPriceSource(body.Source),
		Note:       strings.TrimSpace(body.Note),
		RecordedAt: strings.TrimSpace(body.RecordedAt),
	}
	updated, err := h.store.AddWishPriceRecord(r.Context(), wishID, pt, "ok", pt.Note)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "wish not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

func (h *Handler) DeleteWishPriceRecord(w http.ResponseWriter, r *http.Request) {
	wishID := r.PathValue("id")
	recordID := r.PathValue("recordId")
	updated, err := h.store.DeleteWishPriceRecord(r.Context(), wishID, recordID)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "price record not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, updated)
}

// CheckAndPersistWishPrice runs the 3-tier price check and saves the resulting
// price point or status metadata back to SQLite.
func (h *Handler) CheckAndPersistWishPrice(ctx context.Context, wish model.WishItem, pageCtx *ai.LinkPageContext) (model.WishItem, ai.WishPriceCheckResult, bool, error) {
	res := h.aiSvc.CheckWishPrice(ctx, ai.WishPriceCheckRequest{
		Name:         wish.Name,
		Brand:        wish.Brand,
		Category:     wish.Category,
		SourceURL:    resolveWishSourceURL(wish),
		CurrentPrice: wish.Price,
		PageContext:  pageCtx,
	})

	var (
		updated model.WishItem
		err     error
	)
	if res.Price > 0 {
		source := normalizeWishPriceSource(res.Source)
		updated, err = h.store.AddWishPriceRecord(ctx, wish.ID, model.WishPricePoint{
			WishID:     wish.ID,
			Price:      res.Price,
			Source:     source,
			Note:       res.Note,
			RecordedAt: res.CheckedAt,
		}, res.Status, res.Message)
	} else {
		updated, err = h.store.UpdateWishCheckMeta(ctx, wish.ID, res.CheckedAt, res.Status, res.Message)
	}
	if err != nil {
		return wish, res, false, err
	}
	targetReached := updated.TargetPrice > 0 && updated.Price > 0 && updated.Price <= updated.TargetPrice
	return updated, res, targetReached, nil
}

func (h *Handler) CheckWishPrice(w http.ResponseWriter, r *http.Request) {
	wishID := r.PathValue("id")
	wish, err := h.store.GetWish(r.Context(), wishID)
	if errors.Is(err, repository.ErrNotFound) {
		writeError(w, http.StatusNotFound, "wish not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}

	var body struct {
		PageContext *ai.LinkPageContext `json:"pageContext,omitempty"`
	}
	if r.Body != nil {
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<18)).Decode(&body); err != nil && !errors.Is(err, io.EOF) {
			writeError(w, http.StatusBadRequest, "invalid json body")
			return
		}
	}

	updated, res, targetReached, err := h.CheckAndPersistWishPrice(r.Context(), wish, body.PageContext)
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"wish":          updated,
		"result":        res,
		"targetReached": targetReached,
	})
}

type batchCheckItemResult struct {
	WishID        string  `json:"wishId"`
	Name          string  `json:"name"`
	Price         float64 `json:"price"`
	Source        string  `json:"source"`
	Status        string  `json:"status"`
	Message       string  `json:"message"`
	TargetReached bool    `json:"targetReached"`
}

func (h *Handler) CheckAllWishPrices(w http.ResponseWriter, r *http.Request) {
	waiting, _, _, _, err := h.store.ListWishes(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, err.Error())
		return
	}
	includeAll := r.URL.Query().Get("all") == "1" || r.URL.Query().Get("all") == "true"

	targets := make([]model.WishItem, 0, len(waiting))
	for _, wish := range waiting {
		if includeAll || wish.MonitorEnabled {
			targets = append(targets, wish)
		}
		if len(targets) >= 20 {
			break
		}
	}

	var (
		checkedCount int
		updatedCount int
		hitCount     int
		results      = make([]batchCheckItemResult, 0, len(targets))
		updatedList  = make([]model.WishItem, 0, len(targets))
	)
	for _, wish := range targets {
		if r.Context().Err() != nil {
			break
		}
		checkedCount++
		itemCtx, cancel := context.WithTimeout(r.Context(), 35*time.Second)
		updated, res, reached, err := h.CheckAndPersistWishPrice(itemCtx, wish, nil)
		cancel()
		if err != nil {
			results = append(results, batchCheckItemResult{
				WishID:  wish.ID,
				Name:    wish.Name,
				Status:  "error",
				Message: "保存价格检查结果失败",
			})
			continue
		}
		if res.Price > 0 {
			updatedCount++
		}
		if reached {
			hitCount++
		}
		updatedList = append(updatedList, updated)
		results = append(results, batchCheckItemResult{
			WishID:        updated.ID,
			Name:          updated.Name,
			Price:         res.Price,
			Source:        res.Source,
			Status:        res.Status,
			Message:       res.Message,
			TargetReached: reached,
		})
	}

	writeJSON(w, http.StatusOK, map[string]any{
		"checkedCount": checkedCount,
		"updatedCount": updatedCount,
		"hitCount":     hitCount,
		"results":      results,
		"wishes":       updatedList,
	})
}

// RunScheduledWishPriceChecks checks due monitored wishes sequentially in the background.
func (h *Handler) RunScheduledWishPriceChecks(ctx context.Context) {
	if !h.priceCheckRunning.CompareAndSwap(false, true) {
		return
	}
	defer h.priceCheckRunning.Store(false)

	waiting, _, _, _, err := h.store.ListWishes(ctx)
	if err != nil {
		log.Printf("[price-monitor] list wishes failed: %v", err)
		return
	}
	now := time.Now().UTC()
	var checked, updatedCount, hitCount int

	for _, wish := range waiting {
		if ctx.Err() != nil {
			return
		}
		if !wish.MonitorEnabled || wish.MonitorIntervalHours <= 0 {
			continue
		}
		if wish.LastCheckedAt != "" {
			if last, parseErr := time.Parse(time.RFC3339, wish.LastCheckedAt); parseErr == nil {
				if now.Sub(last) < time.Duration(wish.MonitorIntervalHours)*time.Hour {
					continue
				}
			}
		}

		itemCtx, cancel := context.WithTimeout(ctx, 35*time.Second)
		_, res, reached, err := h.CheckAndPersistWishPrice(itemCtx, wish, nil)
		cancel()
		checked++
		if err != nil {
			log.Printf("[price-monitor] wish=%s check failed: %v", wish.ID, err)
		} else {
			if res.Price > 0 {
				updatedCount++
			}
			if reached {
				hitCount++
			}
			log.Printf("[price-monitor] wish=%s name=%q status=%s source=%s price=%.2f hit=%v",
				wish.ID, wish.Name, res.Status, res.Source, res.Price, reached)
		}

		select {
		case <-ctx.Done():
			return
		case <-time.After(2 * time.Second):
		}
	}

	if checked > 0 {
		log.Printf("[price-monitor] run done checked=%d updated=%d hit=%d", checked, updatedCount, hitCount)
	}
}
