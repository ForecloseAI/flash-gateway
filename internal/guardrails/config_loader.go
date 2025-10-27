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

	// Check topic adherence
	if layer.TopicAdherence.Enabled {
		guardrail := NewTopicAdherenceGuardrail(
			fmt.Sprintf("%s_topic_adherence", layerName),
			1, // Priority 1 for all guardrails
			layer.TopicAdherence.Config,
		)
		guardrails = append(guardrails, guardrail)
		log.Printf("Loaded topic adherence guardrail for %s layer", layerName)
	}

	// Future: Add other guardrail types here
	// if layer.ContentModeration.Enabled { ... }
	// if layer.PromptInjection.Enabled { ... }
	// if layer.PIIFilter.Enabled { ... }

	return guardrails
}
