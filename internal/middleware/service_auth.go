package middleware

import (
	"log"
	"net/http"
	"os"
)

// ServiceAuth middleware verifies service API key for service-to-service authentication
func ServiceAuth(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		serviceKey := r.Header.Get("X-Service-Key")
		expectedKey := os.Getenv("SERVICE_API_KEY")

		// Check if SERVICE_API_KEY is configured
		if expectedKey == "" {
			log.Println("WARNING: SERVICE_API_KEY environment variable not set")
			http.Error(w, "Service authentication not configured", http.StatusInternalServerError)
			return
		}

		// Check if service key header is present
		if serviceKey == "" {
			http.Error(w, "Service key is required. Provide X-Service-Key header", http.StatusUnauthorized)
			return
		}

		// Verify service key matches
		if serviceKey != expectedKey {
			http.Error(w, "Invalid service key", http.StatusForbidden)
			return
		}

		// Service authenticated successfully
		next.ServeHTTP(w, r)
	})
}

// InternalRoutes requires the service key (see ServiceAuth) for the given internal paths and lets every other
// request through unchanged.
func InternalRoutes(paths ...string) func(http.Handler) http.Handler {
	internal := make(map[string]bool, len(paths))
	for _, p := range paths {
		internal[p] = true
	}
	return func(next http.Handler) http.Handler {
		guarded := ServiceAuth(next)
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if internal[r.URL.Path] {
				guarded.ServeHTTP(w, r)
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}
