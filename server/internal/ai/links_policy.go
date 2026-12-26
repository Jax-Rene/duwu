package ai

import (
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"syscall"
	"time"
)

const (
	publicFetchTimeout       = 6 * time.Second
	maxPublicRedirects       = 5
	maxImageDownloadAttempts = 6
	minImageDownloadBytes    = 256
	maxImageDownloadBytes    = 8 << 20
)

var (
	errOutboundBlocked = errors.New("outbound request blocked by policy")

	defaultSafeOutboundClient = newSafeOutboundClient()

	// IANA IPv4 Special-Purpose Address Registry (RFC 6890) non-public ranges,
	// covering unspecified, private, CGNAT/Alibaba metadata, loopback, link-local/IMDS,
	// IETF protocol assignments, TEST-NETs, 6to4 relay, benchmarking, multicast, and reserved.
	blockedIPv4Prefixes = []netip.Prefix{
		netip.MustParsePrefix("0.0.0.0/8"),
		netip.MustParsePrefix("10.0.0.0/8"),
		netip.MustParsePrefix("100.64.0.0/10"),
		netip.MustParsePrefix("127.0.0.0/8"),
		netip.MustParsePrefix("169.254.0.0/16"),
		netip.MustParsePrefix("172.16.0.0/12"),
		netip.MustParsePrefix("192.0.0.0/24"),
		netip.MustParsePrefix("192.0.2.0/24"),
		netip.MustParsePrefix("192.88.99.0/24"),
		netip.MustParsePrefix("192.168.0.0/16"),
		netip.MustParsePrefix("198.18.0.0/15"),
		netip.MustParsePrefix("198.51.100.0/24"),
		netip.MustParsePrefix("203.0.113.0/24"),
		netip.MustParsePrefix("224.0.0.0/4"),
		netip.MustParsePrefix("240.0.0.0/4"),
	}

	// Only 2000::/3 is allocated for public IPv6 global unicast; everything outside
	// (including ::/128, ::1/128, ::/96, ::ffff:0:0/96, ::ffff:0:0:0/96, NAT64 64:ff9b::/96,
	// discard 100::/64, ULA fc00::/7 & AWS IPv6 IMDS fd00:ec2::254, link-local fe80::/10,
	// site-local fec0::/10, and multicast ff00::/8) is rejected.
	ipv6GlobalUnicastPrefix = netip.MustParsePrefix("2000::/3")

	// Special-purpose non-public ranges within 2000::/3.
	blockedIPv6Prefixes = []netip.Prefix{
		netip.MustParsePrefix("2001::/23"),
		netip.MustParsePrefix("2001:db8::/32"),
		netip.MustParsePrefix("2002::/16"),
		netip.MustParsePrefix("3fff::/20"),
	}
)

type safeOutboundRoundTripper struct {
	base http.RoundTripper
}

func (rt *safeOutboundRoundTripper) RoundTrip(req *http.Request) (*http.Response, error) {
	if req == nil || req.URL == nil {
		return nil, fmt.Errorf("%w: missing request URL", errOutboundBlocked)
	}
	if err := validatePublicURL(req.URL); err != nil {
		return nil, err
	}
	return rt.base.RoundTrip(req)
}

func newSafeOutboundTransport() *http.Transport {
	dialer := &net.Dialer{
		Timeout:   4 * time.Second,
		KeepAlive: 30 * time.Second,
		Control:   controlPublicUnicastDial,
	}
	return &http.Transport{
		Proxy:                 nil, // Never inherit HTTP_PROXY/HTTPS_PROXY from environment.
		DialContext:           dialer.DialContext,
		ForceAttemptHTTP2:     true,
		MaxIdleConns:          16,
		IdleConnTimeout:       30 * time.Second,
		TLSHandshakeTimeout:   4 * time.Second,
		ResponseHeaderTimeout: 5 * time.Second,
		ExpectContinueTimeout: 1 * time.Second,
	}
}

func newSafeOutboundClient() *http.Client {
	return newSafeOutboundClientWithBase(newSafeOutboundTransport())
}

func newSafeOutboundClientWithBase(base http.RoundTripper) *http.Client {
	return &http.Client{
		Timeout:       publicFetchTimeout,
		Transport:     &safeOutboundRoundTripper{base: base},
		CheckRedirect: checkPublicRedirect,
	}
}

func (s *Service) publicHTTPClient() *http.Client {
	if s != nil && s.outboundClient != nil {
		return s.outboundClient
	}
	return defaultSafeOutboundClient
}

func checkPublicRedirect(req *http.Request, via []*http.Request) error {
	if len(via) > maxPublicRedirects {
		return fmt.Errorf("%w: too many redirects", errOutboundBlocked)
	}
	if req == nil || req.URL == nil {
		return fmt.Errorf("%w: missing redirect URL", errOutboundBlocked)
	}
	if err := validatePublicURL(req.URL); err != nil {
		return err
	}
	// Strip credentials and prevent leaking query secrets via automatic Referer headers.
	req.Header.Del("Authorization")
	req.Header.Del("Proxy-Authorization")
	req.Header.Del("Cookie")
	req.Header.Del("Referer")
	if len(via) > 0 && via[len(via)-1] != nil && via[len(via)-1].URL != nil {
		if safeRef := sanitizeRefererForTarget(via[len(via)-1].URL.String(), req.URL); safeRef != "" {
			req.Header.Set("Referer", safeRef)
		}
	}
	return nil
}

func validatePublicHTTPURL(raw string) (*url.URL, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return nil, fmt.Errorf("%w: malformed URL", errOutboundBlocked)
	}
	if err := validatePublicURL(u); err != nil {
		return nil, err
	}
	return u, nil
}

func validatePublicURL(u *url.URL) error {
	if u == nil || u.Opaque != "" {
		return fmt.Errorf("%w: invalid URL", errOutboundBlocked)
	}
	scheme := strings.ToLower(u.Scheme)
	if scheme != "http" && scheme != "https" {
		return fmt.Errorf("%w: unsupported scheme", errOutboundBlocked)
	}
	if u.User != nil {
		return fmt.Errorf("%w: URL credentials are not allowed", errOutboundBlocked)
	}
	if u.Host == "" || strings.HasSuffix(u.Host, ":") {
		return fmt.Errorf("%w: missing or malformed host", errOutboundBlocked)
	}

	port := u.Port()
	switch scheme {
	case "http":
		if port != "" && port != "80" {
			return fmt.Errorf("%w: non-standard HTTP port", errOutboundBlocked)
		}
	case "https":
		if port != "" && port != "443" {
			return fmt.Errorf("%w: non-standard HTTPS port", errOutboundBlocked)
		}
	}

	host := u.Hostname()
	if host == "" {
		return fmt.Errorf("%w: missing host", errOutboundBlocked)
	}
	if addr, err := netip.ParseAddr(host); err == nil {
		return validatePublicUnicastIP(addr)
	}
	if strings.ContainsAny(host, ": \t\r\n\\%@/?#") {
		return fmt.Errorf("%w: invalid host", errOutboundBlocked)
	}
	trimmed := strings.TrimSuffix(strings.ToLower(host), ".")
	if trimmed == "" || strings.HasPrefix(trimmed, ".") || strings.Contains(trimmed, "..") {
		return fmt.Errorf("%w: invalid hostname", errOutboundBlocked)
	}
	if isBlockedHostname(trimmed) {
		return fmt.Errorf("%w: non-public hostname", errOutboundBlocked)
	}
	return nil
}

func isBlockedHostname(host string) bool {
	if host == "localhost" ||
		strings.HasSuffix(host, ".localhost") ||
		strings.HasSuffix(host, ".local") ||
		strings.HasSuffix(host, ".internal") ||
		strings.HasSuffix(host, ".localdomain") ||
		strings.HasSuffix(host, ".home.arpa") {
		return true
	}
	lastDot := strings.LastIndexByte(host, '.')
	if lastDot <= 0 || lastDot == len(host)-1 {
		return true
	}
	return isNumericOrHexLabel(host[lastDot+1:])
}

func isNumericOrHexLabel(label string) bool {
	if label == "" {
		return true
	}
	if strings.HasPrefix(label, "0x") && len(label) > 2 {
		for i := 2; i < len(label); i++ {
			c := label[i]
			if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
				return false
			}
		}
		return true
	}
	for i := 0; i < len(label); i++ {
		if label[i] < '0' || label[i] > '9' {
			return false
		}
	}
	return true
}

func controlPublicUnicastDial(network, address string, _ syscall.RawConn) error {
	return validateDialTarget(network, address)
}

func validateDialTarget(network, address string) error {
	switch network {
	case "tcp4", "tcp6":
	default:
		return fmt.Errorf("%w: unsupported dial network", errOutboundBlocked)
	}
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return fmt.Errorf("%w: invalid dial address", errOutboundBlocked)
	}
	if port != "80" && port != "443" {
		return fmt.Errorf("%w: non-standard dial port", errOutboundBlocked)
	}
	addr, err := netip.ParseAddr(host)
	if err != nil {
		return fmt.Errorf("%w: non-IP dial address", errOutboundBlocked)
	}
	return validatePublicUnicastIP(addr)
}

func validatePublicUnicastIP(addr netip.Addr) error {
	if !addr.IsValid() || addr.Zone() != "" {
		return fmt.Errorf("%w: invalid IP address", errOutboundBlocked)
	}
	// Reject IPv4-mapped IPv6 addresses (::ffff:0:0/96) outright; they are non-global per RFC 6890.
	if addr.Is4In6() {
		return fmt.Errorf("%w: IPv4-mapped IPv6 address", errOutboundBlocked)
	}
	if !addr.IsGlobalUnicast() ||
		addr.IsPrivate() ||
		addr.IsLoopback() ||
		addr.IsUnspecified() ||
		addr.IsLinkLocalUnicast() ||
		addr.IsLinkLocalMulticast() ||
		addr.IsMulticast() ||
		addr.IsInterfaceLocalMulticast() {
		return fmt.Errorf("%w: non-public IP address", errOutboundBlocked)
	}
	if addr.Is4() {
		for _, pfx := range blockedIPv4Prefixes {
			if pfx.Contains(addr) {
				return fmt.Errorf("%w: restricted IPv4 range", errOutboundBlocked)
			}
		}
		return nil
	}
	if !ipv6GlobalUnicastPrefix.Contains(addr) {
		return fmt.Errorf("%w: non-global IPv6 range", errOutboundBlocked)
	}
	for _, pfx := range blockedIPv6Prefixes {
		if pfx.Contains(addr) {
			return fmt.Errorf("%w: restricted IPv6 range", errOutboundBlocked)
		}
	}
	return nil
}

// sanitizeRefererForTarget reduces a public HTTP(S) referer to its canonical origin
// (stripping path, query secrets, fragment, and userinfo) and suppresses HTTPS->HTTP downgrades.
func sanitizeRefererForTarget(referer string, target *url.URL) string {
	u, err := validatePublicHTTPURL(referer)
	if err != nil {
		return ""
	}
	if target != nil && strings.EqualFold(u.Scheme, "https") && !strings.EqualFold(target.Scheme, "https") {
		return ""
	}
	return canonicalOrigin(u)
}

func canonicalOrigin(u *url.URL) string {
	host := u.Hostname()
	if strings.Contains(host, ":") {
		host = "[" + host + "]"
	}
	return strings.ToLower(u.Scheme) + "://" + host + "/"
}

// redactURLForLog strips userinfo, query parameters, and fragments before logging.
func redactURLForLog(raw string) string {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil || u.Scheme == "" || u.Host == "" {
		return "<invalid-url>"
	}
	clean := url.URL{
		Scheme: strings.ToLower(u.Scheme),
		Host:   u.Host,
		Path:   u.Path,
	}
	return clean.String()
}

func logBlockedOutbound(kind, rawURL string, err error) {
	if !errors.Is(err, errOutboundBlocked) {
		return
	}
	reason := err
	var ue *url.Error
	if errors.As(err, &ue) && ue.Err != nil {
		reason = ue.Err
	}
	log.Printf("[ai] blocked outbound %s fetch for %s: %v", kind, redactURLForLog(rawURL), reason)
}

// readBoundedImageBody reads an image response up to maxImageDownloadBytes and rejects
// oversized or truncated bodies instead of silently accepting partial bytes.
func readBoundedImageBody(resp *http.Response) ([]byte, bool) {
	if resp == nil || resp.Body == nil || resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, false
	}
	if resp.ContentLength > maxImageDownloadBytes {
		return nil, false
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxImageDownloadBytes+1))
	if err != nil {
		return nil, false
	}
	if len(data) < minImageDownloadBytes || int64(len(data)) > maxImageDownloadBytes {
		return nil, false
	}
	if resp.ContentLength > 0 && int64(len(data)) != resp.ContentLength {
		return nil, false
	}
	return data, true
}
