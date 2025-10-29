package guardrails

import (
	"fmt"
	"log"

	"github.com/NamanArora/flash-gateway/internal/client"
)

// BuildExecutorFromConfig creates a guardrail executor from backend config
func BuildExecutorFromConfig(config *client.Guardrail) (*Executor, error) {
	if config == nil {
		return nil, fmt.Errorf("config is nil")
	}

	var inputGuardrails []Guardrail
	var outputGuardrails []Guardrail

	// Load input layer guardrails
	inputGuardrails = loadLayerGuardrails(config.Configuration.InputLayer, "input")

	// Load output layer guardrails
	outputGuardrails = loadLayerGuardrails(config.Configuration.OutputLayer, "output")

	log.Printf("Loaded %d input guardrails and %d output guardrails for guardrail ID: %s",
		len(inputGuardrails), len(outputGuardrails), config.ID)

	// Create and return executor
	executor := NewExecutor(ExecutorConfig{
		InputGuardrails:  inputGuardrails,
		OutputGuardrails: outputGuardrails,
		MetricsWriter:    nil, // Will be set by proxy handler if needed
		Timeout:          0,   // Will use default timeout
	})
	return executor, nil
}

// loadLayerGuardrails loads guardrails for a specific layer (input/output)
func loadLayerGuardrails(layer client.GuardrailLayerConfig, layerName string) []Guardrail {
	var guardrails []Guardrail

	// Iterate over all guardrail types in the layer (dynamic discovery)
	for guardrailType, typeConfig := range layer {
		// Skip if disabled
		if !typeConfig.Enabled {
			continue
		}

		// Look up factory in registry
		if factory, exists := registry[guardrailType]; exists {
			guardrail, err := factory(
				fmt.Sprintf("%s_%s", layerName, guardrailType),
				1, // Default priority (can be made configurable later)
				typeConfig.Config,
			)
			if err != nil {
				log.Printf("Failed to create %s guardrail: %v", guardrailType, err)
				continue
			}

			guardrails = append(guardrails, guardrail)
			log.Printf("Loaded %s guardrail for %s layer", guardrailType, layerName)
		} else {
			log.Printf("Warning: Unknown guardrail type '%s' (not registered in factory)", guardrailType)
		}
	}

	return guardrails
}
