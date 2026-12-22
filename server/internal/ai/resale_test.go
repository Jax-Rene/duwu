package ai

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestGenerateResaleCopy(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		resp := map[string]any{
			"id":     "resale_1",
			"status": "completed",
			"steps": []map[string]any{
				{
					"type": "model_output",
					"content": []map[string]any{
						{
							"type": "text",
							"text": `{"title":"95新 索尼 A7C2 机身 国行在保","body":"个人自用，2025年京东购入，快门很少，功能完好。","highlights":["个人一手自用","国行在保","箱说配件全"],"suggestedMin":11200,"suggestedMax":12000,"suggestedReason":"全画幅热门机身保值率较高"}`,
						},
					},
				},
			},
		}
		_ = json.NewEncoder(w).Encode(resp)
	}))
	defer srv.Close()

	svc := NewService(t.TempDir(), t.TempDir())
	_, err := svc.SaveConfig(Config{
		APIKey:  "test-key",
		BaseURL: srv.URL,
	})
	if err != nil {
		t.Fatalf("save config: %v", err)
	}

	res, err := svc.GenerateResaleCopy(context.Background(), ResaleRequest{
		Name:         "Sony A7C2",
		Brand:        "Sony",
		Category:     "摄影",
		Price:        13999,
		PurchaseDate: "2025-02-01",
		HeldDays:     300,
		Channel:      "京东自营",
		Condition:    "95新",
		Platform:     "闲鱼",
	})
	if err != nil {
		t.Fatalf("GenerateResaleCopy failed: %v", err)
	}
	if res.Title == "" || res.Body == "" || res.SuggestedMin != 11200 || res.SuggestedMax != 12000 {
		t.Fatalf("unexpected resale result: %+v", res)
	}
}
