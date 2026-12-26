package ai

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"testing"
	"time"
)

type policyRoundTripFunc func(*http.Request) (*http.Response, error)

func (f policyRoundTripFunc) RoundTrip(req *http.Request) (*http.Response, error) {
	return f(req)
}

type failingReader struct {
	data []byte
	read bool
	err  error
}

func (r *failingReader) Read(p []byte) (int, error) {
	if !r.read {
		r.read = true
		n := copy(p, r.data)
		return n, nil
	}
	return 0, r.err
}

func (r *failingReader) Close() error { return nil }

func TestValidatePublicHTTPURL(t *testing.T) {
	allowed := []string{
		"https://www.xiaohongshu.com/goods-detail/123?xsec_token=abc",
		"http://e.tb.cn/h.g8abc",
		"http://item.jd.com:80/100012345.html",
		"https://item.jd.com:443/100012345.html",
		"https://93.184.216.34/item",
		"https://[2606:4700:4700::1111]/item",
		"https://3.cn/abc",
		"https://www.example.com./path",
	}
	for _, raw := range allowed {
		if _, err := validatePublicHTTPURL(raw); err != nil {
			t.Errorf("expected %q to be allowed, got error: %v", raw, err)
		}
	}

	blocked := []string{
		"",
		"/relative/path",
		"//cdn.example.com/a.jpg",
		"file:///etc/passwd",
		"ftp://example.com/file",
		"gopher://example.com/1",
		"data:image/png;base64,AAAA",
		"javascript:alert(1)",
		"https:example.com/opaque",
		"http:///path",
		"https://user:pass@example.com/item",
		"https://user@example.com/item",
		"https://@example.com/item",
		"http://example.com:8080/item",
		"https://example.com:8443/item",
		"http://example.com:443/item",
		"https://example.com:80/item",
		"http://example.com:/item",
		"https://[2606:4700:4700::1111]:/item",
		"http://localhost/item",
		"http://localhost./item",
		"http://api.localhost/item",
		"http://printer.local/item",
		"http://metadata.google.internal/computeMetadata/v1/",
		"http://router.home.arpa/",
		"http://intranet/item",
		"http://example..com/item",
		"http://127.0.0.1/item",
		"http://10.0.0.1/item",
		"http://169.254.169.254/latest/meta-data/",
		"http://100.100.100.200/latest/meta-data/",
		"http://[::1]/item",
		"http://[::ffff:127.0.0.1]/item",
		"http://[fe80::1%25eth0]/item",
		"http://127.1/item",
		"http://0177.0.0.1/item",
		"http://0x7f.0.0.1/item",
		"http://2130706433/item",
		"http://0x7f000001/item",
	}
	for _, raw := range blocked {
		if _, err := validatePublicHTTPURL(raw); !errors.Is(err, errOutboundBlocked) {
			t.Errorf("expected %q to be blocked with errOutboundBlocked, got %v", raw, err)
		}
	}
}

func TestValidatePublicUnicastIP(t *testing.T) {
	allowed := []string{
		"1.1.1.1",
		"8.8.8.8",
		"93.184.216.34",
		"100.63.255.254",
		"100.128.0.1",
		"172.15.255.254",
		"172.32.0.1",
		"223.5.5.5",
		"2606:4700:4700::1111",
		"240e:ff:e020:98c::1",
		"2001:4860:4860::8888",
		"2001:200::1",
	}
	for _, s := range allowed {
		addr := netip.MustParseAddr(s)
		if err := validatePublicUnicastIP(addr); err != nil {
			t.Errorf("expected public unicast IP %s to be allowed, got: %v", s, err)
		}
	}

	blocked := []string{
		"0.0.0.0",
		"0.1.2.3",
		"10.0.0.1",
		"100.64.0.1",
		"100.100.100.200",
		"100.127.255.254",
		"127.0.0.1",
		"127.255.255.254",
		"169.254.0.1",
		"169.254.169.254",
		"172.16.0.1",
		"172.31.255.254",
		"192.0.0.1",
		"192.0.2.1",
		"192.88.99.1",
		"192.168.1.1",
		"198.18.0.1",
		"198.51.100.1",
		"203.0.113.1",
		"224.0.0.1",
		"240.0.0.1",
		"255.255.255.255",
		"::",
		"::1",
		"::127.0.0.1",
		"::ffff:127.0.0.1",
		"::ffff:169.254.169.254",
		"::ffff:10.0.0.1",
		"::ffff:100.64.0.1",
		"::ffff:93.184.216.34",
		"::ffff:0:127.0.0.1",
		"64:ff9b::169.254.169.254",
		"64:ff9b:1::1",
		"100::1",
		"fc00::1",
		"fd00:ec2::254",
		"fe80::1",
		"fe80::1%eth0",
		"fec0::1",
		"ff02::1",
		"2001::1",
		"2001:2::1",
		"2001:db8::1",
		"2002:7f00:1::1",
		"3fff::1",
	}
	for _, s := range blocked {
		addr := netip.MustParseAddr(s)
		if err := validatePublicUnicastIP(addr); !errors.Is(err, errOutboundBlocked) {
			t.Errorf("expected non-public IP %s to be blocked, got: %v", s, err)
		}
	}

	if err := validatePublicUnicastIP(netip.Addr{}); !errors.Is(err, errOutboundBlocked) {
		t.Errorf("expected invalid zero IP to be blocked, got: %v", err)
	}
}

func TestValidateDialTarget(t *testing.T) {
	allowed := []struct {
		network string
		address string
	}{
		{"tcp4", "93.184.216.34:80"},
		{"tcp4", "93.184.216.34:443"},
		{"tcp6", "[2606:4700:4700::1111]:443"},
	}
	for _, tc := range allowed {
		if err := validateDialTarget(tc.network, tc.address); err != nil {
			t.Errorf("expected dial target (%s, %s) allowed, got: %v", tc.network, tc.address, err)
		}
	}

	blocked := []struct {
		network string
		address string
	}{
		{"udp4", "93.184.216.34:443"},
		{"unix", "/var/run/docker.sock"},
		{"tcp4", "93.184.216.34:8080"},
		{"tcp4", "127.0.0.1:80"},
		{"tcp4", "169.254.169.254:80"},
		{"tcp4", "10.0.0.1:443"},
		{"tcp6", "[::1]:443"},
		{"tcp6", "[::ffff:127.0.0.1]:80"},
		{"tcp4", "example.com:443"},
	}
	for _, tc := range blocked {
		if err := validateDialTarget(tc.network, tc.address); !errors.Is(err, errOutboundBlocked) {
			t.Errorf("expected dial target (%s, %s) blocked, got: %v", tc.network, tc.address, err)
		}
	}
}

func TestSafeOutboundTransportConfig(t *testing.T) {
	t.Setenv("HTTP_PROXY", "http://127.0.0.1:8888")
	t.Setenv("HTTPS_PROXY", "http://127.0.0.1:8888")

	tr := newSafeOutboundTransport()
	if tr.Proxy != nil {
		t.Fatalf("expected outbound transport Proxy to be nil (ignore env proxy)")
	}
	if tr.DialContext == nil {
		t.Fatalf("expected outbound transport DialContext to be configured")
	}
	if tr.TLSClientConfig != nil {
		t.Fatalf("expected default TLS hostname verification (nil TLSClientConfig)")
	}

	client := newSafeOutboundClient()
	if client.Timeout != 6*time.Second {
		t.Fatalf("expected 6s client timeout, got %s", client.Timeout)
	}
	if client.CheckRedirect == nil {
		t.Fatalf("expected CheckRedirect policy to be configured")
	}
}

func TestSafeOutboundClientRedirectsAndReferer(t *testing.T) {
	t.Run("bounded_hops_and_header_sanitization", func(t *testing.T) {
		var sawHeaders []http.Header
		client := newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			sawHeaders = append(sawHeaders, req.Header.Clone())
			hop := len(sawHeaders)
			if hop <= maxPublicRedirects {
				nextURL := fmt.Sprintf("https://hop%d.example.com/item?secret=hop%d", hop, hop)
				return &http.Response{
					StatusCode: http.StatusFound,
					Header:     http.Header{"Location": []string{nextURL}},
					Body:       io.NopCloser(strings.NewReader("")),
					Request:    req,
				}, nil
			}
			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     http.Header{"Content-Type": []string{"text/html"}},
				Body:       io.NopCloser(strings.NewReader("ok")),
				Request:    req,
			}, nil
		}))

		req, err := http.NewRequest(http.MethodGet, "https://start.example.com/s?xsec_token=TOPSECRET", nil)
		if err != nil {
			t.Fatalf("new request: %v", err)
		}
		req.Header.Set("Authorization", "Bearer secret")
		req.Header.Set("Cookie", "sid=secret")
		req.Header.Set("Proxy-Authorization", "Basic secret")

		resp, err := client.Do(req)
		if err != nil {
			t.Fatalf("expected %d redirect hops to succeed, got: %v", maxPublicRedirects, err)
		}
		resp.Body.Close()

		if len(sawHeaders) != maxPublicRedirects+1 {
			t.Fatalf("expected %d total requests, got %d", maxPublicRedirects+1, len(sawHeaders))
		}
		// Verify first hop stripped credentials and query secrets from Referer.
		hop1 := sawHeaders[1]
		if hop1.Get("Authorization") != "" || hop1.Get("Cookie") != "" || hop1.Get("Proxy-Authorization") != "" {
			t.Fatalf("expected sensitive headers stripped on redirect, got %+v", hop1)
		}
		if got := hop1.Get("Referer"); got != "https://start.example.com/" {
			t.Fatalf("expected origin-only Referer without query secrets, got %q", got)
		}
		if strings.Contains(hop1.Get("Referer"), "TOPSECRET") {
			t.Fatalf("referer leaked query secret: %q", hop1.Get("Referer"))
		}
	})

	t.Run("https_to_http_downgrade_omits_referer", func(t *testing.T) {
		var secondReferer string
		calls := 0
		client := newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			calls++
			if calls == 1 {
				return &http.Response{
					StatusCode: http.StatusFound,
					Header:     http.Header{"Location": []string{"http://plain.example.com/item"}},
					Body:       io.NopCloser(strings.NewReader("")),
					Request:    req,
				}, nil
			}
			secondReferer = req.Header.Get("Referer")
			return &http.Response{
				StatusCode: http.StatusOK,
				Header:     http.Header{},
				Body:       io.NopCloser(strings.NewReader("ok")),
				Request:    req,
			}, nil
		}))

		req, _ := http.NewRequest(http.MethodGet, "https://secure.example.com/go?token=SECRET", nil)
		req.Header.Set("Referer", "https://origin.example.com/")
		resp, err := client.Do(req)
		if err != nil {
			t.Fatalf("redirect failed: %v", err)
		}
		resp.Body.Close()
		if secondReferer != "" {
			t.Fatalf("expected empty Referer on HTTPS->HTTP redirect downgrade, got %q", secondReferer)
		}
	})

	t.Run("exceeding_redirect_limit_blocked", func(t *testing.T) {
		hop := 0
		client := newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			hop++
			return &http.Response{
				StatusCode: http.StatusFound,
				Header:     http.Header{"Location": []string{fmt.Sprintf("https://hop%d.example.com/", hop)}},
				Body:       io.NopCloser(strings.NewReader("")),
				Request:    req,
			}, nil
		}))

		req, _ := http.NewRequest(http.MethodGet, "https://start.example.com/", nil)
		resp, err := client.Do(req)
		if resp != nil {
			resp.Body.Close()
		}
		if !errors.Is(err, errOutboundBlocked) {
			t.Fatalf("expected redirect limit error wrapping errOutboundBlocked, got: %v", err)
		}
	})

	t.Run("redirect_to_disallowed_target_blocked", func(t *testing.T) {
		targets := []string{
			"http://127.0.0.1/admin",
			"http://169.254.169.254/latest/meta-data/",
			"https://shop.example.com:8443/item",
			"https://user:pass@shop.example.com/item",
			"file:///etc/passwd",
		}
		for _, target := range targets {
			calls := 0
			client := newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
				calls++
				if calls == 1 {
					return &http.Response{
						StatusCode: http.StatusFound,
						Header:     http.Header{"Location": []string{target}},
						Body:       io.NopCloser(strings.NewReader("")),
						Request:    req,
					}, nil
				}
				t.Errorf("base transport should not be called for blocked redirect target %q", target)
				return nil, errors.New("unexpected second hop")
			}))

			req, _ := http.NewRequest(http.MethodGet, "https://short.example.com/go", nil)
			resp, err := client.Do(req)
			if resp != nil {
				resp.Body.Close()
			}
			if !errors.Is(err, errOutboundBlocked) {
				t.Errorf("expected redirect to %q blocked, got: %v", target, err)
			}
			if calls != 1 {
				t.Errorf("expected exactly 1 transport call before blocking %q, got %d", target, calls)
			}
		}
	})
}

func TestSanitizeRefererAndRedactURLForLog(t *testing.T) {
	httpsTarget, _ := url.Parse("https://cdn.example.com/pic.jpg")
	httpTarget, _ := url.Parse("http://cdn.example.com/pic.jpg")

	if got := sanitizeRefererForTarget("https://www.xiaohongshu.com/goods-detail/123?xsec_token=SECRET#frag", httpsTarget); got != "https://www.xiaohongshu.com/" {
		t.Fatalf("unexpected sanitized HTTPS referer: %q", got)
	}
	if got := sanitizeRefererForTarget("https://www.xiaohongshu.com/goods-detail/123?xsec_token=SECRET", httpTarget); got != "" {
		t.Fatalf("expected HTTPS->HTTP referer suppressed, got %q", got)
	}
	if got := sanitizeRefererForTarget("http://127.0.0.1/internal?secret=1", httpsTarget); got != "" {
		t.Fatalf("expected non-public referer suppressed, got %q", got)
	}
	if got := sanitizeRefererForTarget("https://user:pass@shop.example.com/item", httpsTarget); got != "" {
		t.Fatalf("expected credentialed referer suppressed, got %q", got)
	}

	redacted := redactURLForLog("https://user:pass@shop.example.com/goods/123?xsec_token=SECRET&uid=42#section")
	if redacted != "https://shop.example.com/goods/123" {
		t.Fatalf("unexpected redacted URL: %q", redacted)
	}
	if strings.Contains(redacted, "SECRET") || strings.Contains(redacted, "pass") || strings.Contains(redacted, "section") {
		t.Fatalf("redacted URL leaked sensitive parts: %q", redacted)
	}
}

func TestDownloadProductImagesBoundsAndTruncation(t *testing.T) {
	validJpeg := append([]byte{0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46}, make([]byte, 512)...)

	t.Run("bounds_attempted_downloads", func(t *testing.T) {
		var attempts int
		svc := NewService(t.TempDir(), t.TempDir())
		svc.outboundClient = newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			attempts++
			return &http.Response{
				StatusCode: http.StatusNotFound,
				Header:     http.Header{},
				Body:       io.NopCloser(strings.NewReader("missing")),
				Request:    req,
			}, nil
		}))

		urls := make([]string, 0, 12)
		for i := 0; i < 12; i++ {
			urls = append(urls, fmt.Sprintf("https://cdn.example.com/img-%d.jpg", i))
		}
		imgs := svc.downloadProductImages(context.Background(), urls, "https://shop.example.com/p?token=SECRET", 2)
		if len(imgs) != 0 {
			t.Fatalf("expected 0 images, got %d", len(imgs))
		}
		if attempts != maxImageDownloadAttempts {
			t.Fatalf("expected attempts capped at %d, got %d", maxImageDownloadAttempts, attempts)
		}
	})

	t.Run("rejects_oversized_and_truncated_images_and_sanitizes_referer", func(t *testing.T) {
		oversized := make([]byte, maxImageDownloadBytes+1)
		copy(oversized, validJpeg)

		var seenValidReferer string
		svc := NewService(t.TempDir(), t.TempDir())
		svc.outboundClient = newSafeOutboundClientWithBase(policyRoundTripFunc(func(req *http.Request) (*http.Response, error) {
			switch req.URL.Path {
			case "/too-big-header.jpg":
				return &http.Response{
					StatusCode:    http.StatusOK,
					ContentLength: maxImageDownloadBytes + 100,
					Header:        http.Header{"Content-Type": []string{"image/jpeg"}},
					Body:          io.NopCloser(bytes.NewReader(validJpeg)),
					Request:       req,
				}, nil
			case "/too-big-chunked.jpg":
				return &http.Response{
					StatusCode:    http.StatusOK,
					ContentLength: -1,
					Header:        http.Header{"Content-Type": []string{"image/jpeg"}},
					Body:          io.NopCloser(bytes.NewReader(oversized)),
					Request:       req,
				}, nil
			case "/truncated-eof.jpg":
				return &http.Response{
					StatusCode:    http.StatusOK,
					ContentLength: 4096,
					Header:        http.Header{"Content-Type": []string{"image/jpeg"}},
					Body:          &failingReader{data: validJpeg, err: io.ErrUnexpectedEOF},
					Request:       req,
				}, nil
			case "/good.jpg":
				seenValidReferer = req.Header.Get("Referer")
				return &http.Response{
					StatusCode:    http.StatusOK,
					ContentLength: int64(len(validJpeg)),
					Header:        http.Header{"Content-Type": []string{"image/jpeg"}},
					Body:          io.NopCloser(bytes.NewReader(validJpeg)),
					Request:       req,
				}, nil
			default:
				return &http.Response{
					StatusCode: http.StatusNotFound,
					Header:     http.Header{},
					Body:       io.NopCloser(strings.NewReader("")),
					Request:    req,
				}, nil
			}
		}))

		urls := []string{
			"https://cdn.example.com/too-big-header.jpg",
			"https://cdn.example.com/too-big-chunked.jpg",
			"https://cdn.example.com/truncated-eof.jpg",
			"https://cdn.example.com/good.jpg",
		}
		imgs := svc.downloadProductImages(context.Background(), urls, "https://www.xiaohongshu.com/goods-detail/123?xsec_token=TOPSECRET", 2)
		if len(imgs) != 1 || imgs[0].SourceURL != "https://cdn.example.com/good.jpg" {
			t.Fatalf("expected only valid non-truncated image accepted, got %+v", imgs)
		}
		if seenValidReferer != "https://www.xiaohongshu.com/" {
			t.Fatalf("expected sanitized origin-only Referer, got %q", seenValidReferer)
		}
	})
}
