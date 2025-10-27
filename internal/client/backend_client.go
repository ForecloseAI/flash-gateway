package client

import (
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"time"
)

// GuardrailTypeConfig holds configuration for a single guardrail type
type GuardrailTypeConfig struct {
	Enabled bool                   `json:"enabled"`
	Config  map[string]interface{} `json:"config"`
}

// GuardrailLayerConfig holds all guardrail types for a layer
type GuardrailLayerConfig struct {
	ContentModeration GuardrailTypeConfig `json:"content_moderation"`
	TopicAdherence    GuardrailTypeConfig `json:"topic_adherence"`
	PromptInjection   GuardrailTypeConfig `json:"prompt_injection"`
	PIIFilter         GuardrailTypeConfig `json:"pii_filter"`
}

// GuardrailConfiguration holds input and output layer configurations
type GuardrailConfiguration struct {
	InputLayer  GuardrailLayerConfig `json:"input_layer"`
	OutputLayer GuardrailLayerConfig `json:"output_layer"`
}

// GuardrailMetrics holds metrics data
type GuardrailMetrics struct {
	TotalRequests int     `json:"total_requests"`
	TotalTriggers int     `json:"total_triggers"`
	AvgLatencyMs  float64 `json:"avg_latency_ms"`
}

// Guardrail represents a guardrail configuration from the backend
type Guardrail struct {
	ID             string                 `json:"id"`
	Name           string                 `json:"name"`
	Description    string                 `json:"description"`
	OrganizationID string                 `json:"organization_id"`
	ProjectID      string                 `json:"project_id"`
	Configuration  GuardrailConfiguration `json:"configuration"`
	Metrics        GuardrailMetrics       `json:"metrics"`
	CreatedAt      string                 `json:"created_at"`
	UpdatedAt      string                 `json:"updated_at"`
}

// APIResponse wraps the backend API response
type APIResponse struct {
	Success bool       `json:"success"`
	Data    *Guardrail `json:"data,omitempty"`
	Error   string     `json:"error,omitempty"`
}

// BackendClient handles communication with the backend API
type BackendClient struct {
	baseURL    string
	serviceKey string
	httpClient *http.Client
}

// NewBackendClient creates a new backend API client
func NewBackendClient() *BackendClient {
	baseURL := os.Getenv("BACKEND_API_URL")
	if baseURL == "" {
		baseURL = "http://localhost:3001" // Default for local development
	}

	serviceKey := os.Getenv("SERVICE_API_KEY")
	if serviceKey == "" {
		fmt.Println("WARNING: SERVICE_API_KEY environment variable not set")
	}

	return &BackendClient{
		baseURL:    baseURL,
		serviceKey: serviceKey,
		httpClient: &http.Client{
			Timeout: 10 * time.Second,
		},
	}
}

// FetchGuardrailConfig fetches guardrail configuration by ID
func (c *BackendClient) FetchGuardrailConfig(id string) (*Guardrail, error) {
	url := fmt.Sprintf("%s/api/v1/guardrails/%s", c.baseURL, id)

	// Create request
	req, err := http.NewRequest("GET", url, nil)
	if err != nil {
		return nil, fmt.Errorf("failed to create request: %w", err)
	}

	// Add service authentication header
	if c.serviceKey != "" {
		req.Header.Set("X-Service-Key", c.serviceKey)
	}

	// Execute request
	resp, err := c.httpClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("failed to fetch guardrail config: %w", err)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(resp.Body)
		return nil, fmt.Errorf("backend returned status %d: %s", resp.StatusCode, string(body))
	}

	var apiResp APIResponse
	if err := json.NewDecoder(resp.Body).Decode(&apiResp); err != nil {
		return nil, fmt.Errorf("failed to decode response: %w", err)
	}

	if !apiResp.Success || apiResp.Data == nil {
		return nil, fmt.Errorf("backend returned error: %s", apiResp.Error)
	}

	return apiResp.Data, nil
}
