package handlers

import (
	"encoding/json"
	"net/http"
	"os"

	"gopkg.in/yaml.v3"
)

// GuardrailParameter defines a configurable parameter for a guardrail
type GuardrailParameter struct {
	Name        string        `json:"name" yaml:"name"`
	Type        string        `json:"type" yaml:"type"`
	Description string        `json:"description" yaml:"description"`
	Default     interface{}   `json:"default" yaml:"default"`
	Options     []string      `json:"options,omitempty" yaml:"options,omitempty"`
}

// GuardrailMetadata contains information about a guardrail type
type GuardrailMetadata struct {
	Type                   string                `json:"type" yaml:"type"`
	Name                   string                `json:"name" yaml:"name"`
	Description            string                `json:"description" yaml:"description"`
	Icon                   string                `json:"icon" yaml:"icon"`
	ConfigurableParameters []GuardrailParameter  `json:"configurable_parameters" yaml:"configurable_parameters"`
	Status                 string                `json:"status,omitempty" yaml:"status,omitempty"`
}

// GuardrailsConfig represents the YAML file structure
type GuardrailsConfig struct {
	Guardrails []GuardrailMetadata `yaml:"guardrails"`
}

// Global cache for guardrails metadata
var cachedGuardrails *GuardrailsConfig

// LoadGuardrailsMetadata loads metadata from YAML file
func LoadGuardrailsMetadata(configPath string) error {
	data, err := os.ReadFile(configPath)
	if err != nil {
		return err
	}

	var config GuardrailsConfig
	if err := yaml.Unmarshal(data, &config); err != nil {
		return err
	}

	cachedGuardrails = &config
	return nil
}

// GetSupportedGuardrailsHandler returns list of supported guardrails
func GetSupportedGuardrailsHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}

	if cachedGuardrails == nil {
		http.Error(w, "Guardrails metadata not loaded", http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)

	response := map[string]interface{}{
		"success": true,
		"data":    cachedGuardrails.Guardrails,
	}

	if err := json.NewEncoder(w).Encode(response); err != nil {
		http.Error(w, "Failed to encode response", http.StatusInternalServerError)
	}
}
