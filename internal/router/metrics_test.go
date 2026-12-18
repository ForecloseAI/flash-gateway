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
