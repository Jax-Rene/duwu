package ai

import "net/http"

// SetOutboundClientForTest injects an HTTP client for public page and image
// retrieval in trusted in-process httptest fixtures. Compiled only under go test.
func (s *Service) SetOutboundClientForTest(c *http.Client) {
	s.outboundClient = c
}
