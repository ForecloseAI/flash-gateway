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
