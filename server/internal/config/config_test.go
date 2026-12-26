package config_test

import (
	"errors"
	"testing"

	"github.com/duwu/server/internal/config"
)

func clearDuwuEnv(t *testing.T) {
	t.Helper()
	for _, key := range []string{
		"DUWU_ADDR",
		"DUWU_DATA_DIR",
		"DUWU_DB_PATH",
		"DUWU_UPLOAD_DIR",
		"DUWU_API_TOKEN",
		"DUWU_PUBLIC_UPLOADS",
	} {
		t.Setenv(key, "")
	}
}

func TestLoadDefaultsToPrivateAndRequiresToken(t *testing.T) {
	clearDuwuEnv(t)

	cfg := config.Load()
	if cfg.Addr != ":8080" {
		t.Fatalf("expected default addr :8080, got %q", cfg.Addr)
	}
	if cfg.PublicUploads {
		t.Fatalf("expected PublicUploads to default to false")
	}
	if err := cfg.Validate(); !errors.Is(err, config.ErrEmptyAPIToken) {
		t.Fatalf("expected ErrEmptyAPIToken on empty config, got %v", err)
	}
}

func TestLoadPublicUploadsRequiresExplicitTrue(t *testing.T) {
	cases := []struct {
		raw  string
		want bool
	}{
		{"", false},
		{"false", false},
		{"0", false},
		{"no", false},
		{"1", false},
		{"yes", false},
		{"on", false},
		{"true", true},
		{"TRUE", true},
		{"  TrUe  ", true},
	}

	for _, tc := range cases {
		t.Run("raw="+tc.raw, func(t *testing.T) {
			clearDuwuEnv(t)
			t.Setenv("DUWU_PUBLIC_UPLOADS", tc.raw)
			cfg := config.Load()
			if cfg.PublicUploads != tc.want {
				t.Fatalf("DUWU_PUBLIC_UPLOADS=%q: got PublicUploads=%v, want %v", tc.raw, cfg.PublicUploads, tc.want)
			}
		})
	}
}

func TestValidateToken(t *testing.T) {
	for _, tt := range []struct {
		token string
		want  error
	}{
		{"", config.ErrEmptyAPIToken},
		{"  ", config.ErrWhitespaceAPIToken},
		{"abc def", config.ErrWhitespaceAPIToken},
		{"a\nb", config.ErrWhitespaceAPIToken},
		{config.DefaultComposePlaceholderToken, config.ErrPlaceholderAPIToken},
		{"dev-token", config.ErrPlaceholderAPIToken},
		{"my-private-test-token", nil},
	} {
		if err := (config.Config{APIToken: tt.token}).Validate(); !errors.Is(err, tt.want) {
			t.Fatalf("got %v, want %v", err, tt.want)
		}
	}
}
