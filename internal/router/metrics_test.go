package router

import (
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/NamanArora/flash-gateway/internal/config"
	"github.com/NamanArora/flash-gateway/internal/storage"
)

// gatewayWithMetrics builds the full gateway handler with logging on (so /metrics is served) and a known service key.
func gatewayWithMetrics(t *testing.T) http.Handler {
	t.Setenv("SERVICE_API_KEY", "test-service-key")
	writer := storage.NewAsyncLogWriter(storage.AsyncLogWriterConfig{})
	return New(&config.Config{}, writer).Handler()
}

// getMetrics sends GET <path> with the given service key (none when empty) and returns the status code.
func getMetrics(h http.Handler, path, key string) int {
	req := httptest.NewRequest(http.MethodGet, path, nil)
	if key != "" {
		req.Header.Set("X-Service-Key", key)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code
}

func TestMetricsRequiresServiceKey(t *testing.T) {
	h := gatewayWithMetrics(t)
	cases := []struct {
		name, key string
		want      int
	}{
		{"no key", "", http.StatusUnauthorized},
		{"wrong key", "not-the-service-key", http.StatusForbidden},
		{"service key", "test-service-key", http.StatusOK},
	}
	for _, c := range cases {
		if got := getMetrics(h, "/metrics", c.key); got != c.want {
			t.Errorf("%s: GET /metrics = %d, want %d", c.name, got, c.want)
		}
	}
}

// Every path that reaches the metrics handler must need the service key, including the percent-encoded form and
// the guardrail-prefixed form (ExtractGuardrailID strips /grd_<id>/ before routing).
func TestMetricsRequiresServiceKeyOnEveryPath(t *testing.T) {
	h := gatewayWithMetrics(t)
	for _, path := range []string{"/metrics", "/%6detrics", "/grd_t3stg8rd/metrics"} {
		if got := getMetrics(h, path, ""); got != http.StatusUnauthorized {
			t.Errorf("no key: GET %s = %d, want 401", path, got)
		}
		if got := getMetrics(h, path, "not-the-service-key"); got != http.StatusForbidden {
			t.Errorf("wrong key: GET %s = %d, want 403", path, got)
		}
		if got := getMetrics(h, path, "test-service-key"); got != http.StatusOK {
			t.Errorf("service key: GET %s = %d, want 200", path, got)
		}
	}
}
