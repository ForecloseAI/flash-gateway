package guardrails

import (
	"context"
	"fmt"
	"strings"
)

func init() {
	// Register topic adherence guardrail factory
	Register("topic_adherence", func(name string, priority int, config map[string]interface{}) (Guardrail, error) {
		return NewTopicAdherenceGuardrail(name, priority, config), nil
	})
}

// TopicAdherenceGuardrail checks if content adheres to allowed topics
type TopicAdherenceGuardrail struct {
	name          string
	priority      int
	allowedTopics []string
	config        map[string]interface{}
}

// NewTopicAdherenceGuardrail creates a new topic adherence guardrail
func NewTopicAdherenceGuardrail(name string, priority int, config map[string]interface{}) *TopicAdherenceGuardrail {
	g := &TopicAdherenceGuardrail{
		name:          name,
		priority:      priority,
		config:        config,
		allowedTopics: []string{},
	}

	// Extract allowed topics from config
	if topics, ok := config["topics"].([]interface{}); ok {
		for _, topic := range topics {
			if topicStr, ok := topic.(string); ok {
				g.allowedTopics = append(g.allowedTopics, strings.ToLower(topicStr))
			}
		}
	}

	return g
}

// Name returns the guardrail's name
func (g *TopicAdherenceGuardrail) Name() string {
	return g.name
}

// Priority returns the guardrail's priority
func (g *TopicAdherenceGuardrail) Priority() int {
	return g.priority
}

// Check validates if content adheres to allowed topics
func (g *TopicAdherenceGuardrail) Check(ctx context.Context, content string) (*Result, error) {
	select {
	case <-ctx.Done():
		return nil, ctx.Err()
	default:
	}

	// If no topics configured, pass by default
	if len(g.allowedTopics) == 0 {
		score := 1.0
		return &Result{
			Passed: true,
			Score:  &score,
			Reason: "No topic restrictions configured",
			Metadata: map[string]interface{}{
				"guardrail_type":  "topic_adherence",
				"allowed_topics":  g.allowedTopics,
				"content_length":  len(content),
			},
		}, nil
	}

	// Check if content contains any allowed topic
	contentLower := strings.ToLower(content)
	for _, topic := range g.allowedTopics {
		if strings.Contains(contentLower, topic) {
			score := 1.0
			return &Result{
				Passed: true,
				Score:  &score,
				Reason: fmt.Sprintf("Content adheres to topic: %s", topic),
				Metadata: map[string]interface{}{
					"guardrail_type": "topic_adherence",
					"matched_topic":  topic,
					"allowed_topics": g.allowedTopics,
				},
			}, nil
		}
	}

	// No topics matched - fail
	score := 0.0
	return &Result{
		Passed: false,
		Score:  &score,
		Reason: fmt.Sprintf("Content does not adhere to allowed topics: %v", g.allowedTopics),
		Metadata: map[string]interface{}{
			"guardrail_type": "topic_adherence",
			"allowed_topics": g.allowedTopics,
		},
	}, nil
}
