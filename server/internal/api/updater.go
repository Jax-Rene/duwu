package api

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"
)

const githubRepo = "Jax-Rene/guiwu"

var (
	reValidTag  = regexp.MustCompile(`^v[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$`)
	reValidFile = regexp.MustCompile(`^guiwu-[A-Za-z0-9._-]+\.apk$`)
)

type ReleaseAssetInfo struct {
	Name      string `json:"name"`
	Size      int64  `json:"size"`
	DirectURL string `json:"directUrl"`
	ProxyPath string `json:"proxyPath"`
}

type ReleaseInfo struct {
	TagName     string             `json:"tagName"`
	Version     string             `json:"version"`
	Title       string             `json:"title"`
	Notes       string             `json:"notes"`
	PublishedAt string             `json:"publishedAt"`
	Assets      []ReleaseAssetInfo `json:"assets"`
}

type UpdateProxy struct {
	mu        sync.Mutex
	cached    *ReleaseInfo
	expiresAt time.Time
	client    *http.Client
}

func NewUpdateProxy() *UpdateProxy {
	return &UpdateProxy{
		client: &http.Client{Timeout: 15 * time.Second},
	}
}

func (u *UpdateProxy) fetchLatest() (*ReleaseInfo, error) {
	u.mu.Lock()
	if u.cached != nil && time.Now().Before(u.expiresAt) {
		c := *u.cached
		u.mu.Unlock()
		return &c, nil
	}
	u.mu.Unlock()

	req, err := http.NewRequest(http.MethodGet, "https://api.github.com/repos/"+githubRepo+"/releases/latest", nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "guiwud-updater/1.0")

	resp, err := u.client.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("github api status %d", resp.StatusCode)
	}

	var raw struct {
		TagName     string `json:"tag_name"`
		Name        string `json:"name"`
		Body        string `json:"body"`
		PublishedAt string `json:"published_at"`
		Assets      []struct {
			Name               string `json:"name"`
			Size               int64  `json:"size"`
			BrowserDownloadURL string `json:"browser_download_url"`
		} `json:"assets"`
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&raw); err != nil {
		return nil, err
	}

	info := &ReleaseInfo{
		TagName:     raw.TagName,
		Version:     strings.TrimPrefix(raw.TagName, "v"),
		Title:       raw.Name,
		Notes:       raw.Body,
		PublishedAt: raw.PublishedAt,
		Assets:      make([]ReleaseAssetInfo, 0, len(raw.Assets)),
	}
	for _, a := range raw.Assets {
		if !strings.HasSuffix(strings.ToLower(a.Name), ".apk") {
			continue
		}
		info.Assets = append(info.Assets, ReleaseAssetInfo{
			Name:      a.Name,
			Size:      a.Size,
			DirectURL: a.BrowserDownloadURL,
			ProxyPath: fmt.Sprintf("/app-update/download/%s/%s", raw.TagName, a.Name),
		})
	}

	u.mu.Lock()
	u.cached = info
	u.expiresAt = time.Now().Add(45 * time.Second)
	u.mu.Unlock()

	return info, nil
}

func (u *UpdateProxy) LatestJSON(w http.ResponseWriter, _ *http.Request) {
	info, err := u.fetchLatest()
	if err != nil {
		writeError(w, http.StatusBadGateway, "fetch latest release failed: "+err.Error())
		return
	}
	writeJSON(w, http.StatusOK, info)
}

func (u *UpdateProxy) LatestAPK(w http.ResponseWriter, r *http.Request) {
	info, err := u.fetchLatest()
	if err != nil || len(info.Assets) == 0 {
		writeError(w, http.StatusNotFound, "no apk release available")
		return
	}
	// Prefer arm64-v8a slim APK for modern Android phones; fall back to first APK.
	chosen := info.Assets[0]
	for _, a := range info.Assets {
		if strings.Contains(a.Name, "arm64") {
			chosen = a
			break
		}
	}
	http.Redirect(w, r, chosen.ProxyPath, http.StatusFound)
}

func (u *UpdateProxy) DownloadAPK(w http.ResponseWriter, r *http.Request) {
	tag := r.PathValue("tag")
	file := r.PathValue("file")
	if !reValidTag.MatchString(tag) || !reValidFile.MatchString(file) {
		writeError(w, http.StatusBadRequest, "invalid release tag or apk filename")
		return
	}

	upstreamURL := fmt.Sprintf("https://github.com/%s/releases/download/%s/%s", githubRepo, tag, file)
	streamClient := &http.Client{Timeout: 10 * time.Minute}
	req, err := http.NewRequestWithContext(r.Context(), http.MethodGet, upstreamURL, nil)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "build request failed")
		return
	}
	req.Header.Set("User-Agent", "guiwud-updater/1.0")
	resp, err := streamClient.Do(req)
	if err != nil {
		writeError(w, http.StatusBadGateway, "upstream download failed")
		return
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		writeError(w, resp.StatusCode, "upstream asset not found")
		return
	}

	w.Header().Set("Content-Type", "application/vnd.android.package-archive")
	w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="%s"`, file))
	if cl := resp.Header.Get("Content-Length"); cl != "" {
		w.Header().Set("Content-Length", cl)
	}
	w.WriteHeader(http.StatusOK)
	_, _ = io.Copy(w, resp.Body)
}
