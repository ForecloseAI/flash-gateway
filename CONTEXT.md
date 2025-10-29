# Dynamic Guardrail Loading Feature

## Overview

The gateway supports dynamic guardrail loading by fetching configurations from the million backend API based on a guardrail ID embedded in the request URL. This allows users to create and manage guardrails through the million UI and have them automatically enforced by the gateway.

## Request Flow

```
1. User Request:
   POST /grd_abc12345/v1/chat/completions

2. Gateway extracts guardrail ID:
   - Middleware extracts: grd_abc12345
   - Strips from path: /v1/chat/completions
   - Stores in context: "guardrail_id"

3. Gateway fetches configuration:
   - Calls: GET http://backend:3001/api/v1/guardrails/grd_abc12345
   - Authenticates with: X-Service-Key header
   - Receives: Full guardrail configuration JSON

4. Gateway builds executor:
   - Parses input_layer and output_layer configs
   - Creates guardrail instances for enabled types
   - Builds executor with parallel execution support

5. Gateway executes guardrails:
   - Input guardrails run on request body (parallel within priority groups)
   - Request proxied to provider if passed
   - Output guardrails run on response body (parallel within priority groups)
   - Override response returned if blocked
```

## Backend API Integration

### Endpoint: GET /api/v1/guardrails/:id

**Authentication:** Service API Key (X-Service-Key header)

**Response Format:**
```json
{
  "success": true,
  "data": {
    "id": "grd_abc12345",
    "name": "My Guardrail",
    "description": "Production safety guardrail",
    "organization_id": "uuid",
    "project_id": "uuid",
    "configuration": {
      "input_layer": {
        "content_moderation": {
          "enabled": false,
          "config": {}
        },
        "topic_adherence": {
          "enabled": true,
          "config": {
            "topics": ["technology", "science", "programming"]
          }
        },
        "prompt_injection": {
          "enabled": false,
          "config": {}
        },
        "pii_filter": {
          "enabled": false,
          "config": {}
        }
      },
      "output_layer": {
        "content_moderation": {
          "enabled": false,
          "config": {}
        },
        "topic_adherence": {
          "enabled": true,
          "config": {
            "topics": ["technology", "science", "programming"]
          }
        },
        "prompt_injection": {
          "enabled": false,
          "config": {}
        },
        "pii_filter": {
          "enabled": false,
          "config": {}
        }
      }
    },
    "metrics": {
      "total_requests": 0,
      "total_triggers": 0,
      "avg_latency_ms": 0
    },
    "created_at": "2025-01-01T00:00:00Z",
    "updated_at": "2025-01-01T00:00:00Z"
  }
}
```

## Gateway Implementation

### Key Files

**Middleware Layer**
- `internal/middleware/middleware.go` - `ExtractGuardrailID` middleware
  - Validates URL format: `/grd_[8 alphanumeric chars]/...`
  - Extracts guardrail ID and stores in context
  - Strips ID from path before routing to provider
  - Returns 400 if ID missing or invalid format

**Backend Client**
- `internal/client/backend_client.go` - HTTP client for backend API
  - `BackendClient` struct with HTTP client and service key
  - `FetchGuardrailConfig(id string)` fetches config by ID
  - Adds `X-Service-Key` header for authentication
  - Parses JSON response into Go structs

**Guardrail Implementations**
- `internal/guardrails/topic_adherence.go` - Topic adherence guardrail
  - Checks if content contains allowed topic keywords
  - Configurable via `topics` array in config
  - Case-insensitive keyword matching
  - Returns passed if any topic matches, failed if none match

**Configuration Loader**
- `internal/guardrails/config_loader.go` - Dynamic executor builder
  - `BuildExecutorFromConfig()` transforms backend JSON to executor
  - `loadLayerGuardrails()` creates instances for enabled types
  - Supports input and output layers separately
  - Returns ready-to-use executor with parallel execution

**Request Handler**
- `internal/handlers/proxy.go` - Main proxy handler
  - `loadDynamicGuardrails()` fetches config and builds executor
  - Called on every request (no caching)
  - Replaces static guardrail executor with dynamic one
  - Returns 500 if config fetch fails

### Guardrail Execution Model

**Parallel Execution:**
- Guardrails with same priority execute in parallel (goroutines + errgroup)
- Different priorities execute sequentially (lower number = higher priority)
- All guardrails default to priority 1
- First failure stops execution immediately
- Successful guardrails can modify content for next priority group

**Supported Types (Currently):**
- `topic_adherence` - Keyword-based topic validation (implemented)
- `content_moderation` - Content safety checks (placeholder)
- `prompt_injection` - Injection attack detection (placeholder)
- `pii_filter` - PII/sensitive data filtering (placeholder)

**Future Extensions:**
To add new guardrail types:
1. Create new file in `internal/guardrails/` (e.g., `content_moderation.go`)
2. Implement `Guardrail` interface (`Name()`, `Check()`, `Priority()`)
3. Register factory in `init()` function
4. Update `loadLayerGuardrails()` to check for enabled type

## Service Authentication

### Overview
Gateway authenticates to backend using a shared service API key. This provides service-to-service authentication without requiring user context.

### Configuration

**Backend (.env):**
```bash
SERVICE_API_KEY=your-secure-random-key-here
```

**Gateway (.env or docker-compose.yml):**
```bash
SERVICE_API_KEY=your-secure-random-key-here
BACKEND_API_URL=http://backend-host:3001
```

**Key Requirements:**
- Same key value must be set in both backend and gateway
- Use cryptographically secure random key (e.g., `openssl rand -hex 32`)
- Store securely (environment variables, secrets manager)
- Rotate periodically for security

### Backend Implementation

**Middleware:** `server/src/middleware/serviceAuth.ts`
- `authenticateServiceKey` checks `X-Service-Key` header
- Returns 401 if header missing
- Returns 403 if key doesn't match
- Returns 500 if `SERVICE_API_KEY` not configured

**Protected Endpoint:** `GET /api/v1/guardrails/:id`
- Uses `authenticateServiceKey` middleware
- No user authentication required
- No organization access check (service-level trust)

### Gateway Implementation

**Client Authentication:** `internal/client/backend_client.go`
- Reads `SERVICE_API_KEY` from environment on startup
- Adds `X-Service-Key` header to all backend requests
- Logs warning if key not set

## Network Configuration

### Docker Deployment

**Problem:** Gateway running in Docker cannot reach `localhost:3001`

**Solutions:**

1. **Docker Desktop (Mac/Windows):**
   ```bash
   BACKEND_API_URL=http://host.docker.internal:3001
   ```

2. **Linux:**
   ```bash
   BACKEND_API_URL=http://172.17.0.1:3001
   ```

3. **Both in Docker Compose (Recommended):**
   ```yaml
   services:
     backend:
       container_name: backend-app
       ports:
         - "3001:3001"

     gateway:
       environment:
         - BACKEND_API_URL=http://backend-app:3001
   ```

### Production Deployment

**AWS/Cloud:**
- Use internal service discovery (ECS service names, K8s services, etc.)
- Example: `BACKEND_API_URL=http://backend-service.internal:3001`
- Use VPC networking for security (no public internet)
- Store `SERVICE_API_KEY` in secrets manager (AWS Secrets Manager, K8s Secrets)

## Environment Variables

### Required Variables

**Gateway:**
```bash
# Backend API connection
BACKEND_API_URL=http://backend-host:3001

# Service authentication
SERVICE_API_KEY=your-secure-key

# Optional - defaults shown
PORT=8080
LOG_LEVEL=info
```

**Backend:**
```bash
# Service authentication
SERVICE_API_KEY=your-secure-key

# Database connection
SUPABASE_URL=https://your-project.supabase.co
SUPABASE_SERVICE_ROLE_KEY=your-service-role-key

# Optional
PORT=3001
NODE_ENV=production
```

## Testing

### Local Development Setup

1. **Start Backend:**
   ```bash
   cd /path/to/million/server
   export SERVICE_API_KEY=test-key-local-dev
   npm run dev
   ```

2. **Start Gateway:**
   ```bash
   cd /path/to/gateway
   export SERVICE_API_KEY=test-key-local-dev
   export BACKEND_API_URL=http://localhost:3001
   ./gateway
   ```

3. **Create Guardrail in Million UI:**
   - Navigate to Guardrails tab
   - Create new guardrail with ID (e.g., `grd_abc12345`)
   - Enable topic adherence with topics: ["test", "demo"]

4. **Test Request:**
   ```bash
   curl -X POST http://localhost:8080/grd_abc12345/v1/chat/completions \
     -H "Content-Type: application/json" \
     -H "Authorization: Bearer your-provider-key" \
     -d '{
       "model": "gpt-4",
       "messages": [{"role": "user", "content": "This is a test message"}]
     }'
   ```

### Expected Behavior

**Success Case (Topic Matches):**
- Gateway extracts: `grd_abc12345`
- Fetches config from backend
- Loads topic adherence guardrail
- Checks input: "test" found in content
- Input guardrail passes
- Proxies to OpenAI
- Checks output: topic adherence runs
- Returns response to client

**Blocked Case (Topic Doesn't Match):**
- Input contains no matching topics
- Input guardrail fails
- Returns override response (generic safe message)
- Request never reaches OpenAI
- 200 status with blocked content

**Error Cases:**
- Invalid guardrail ID format → 400 Bad Request
- Guardrail ID not found in backend → 404 Not Found
- Wrong service key → 403 Forbidden
- Backend unreachable → 500 Internal Server Error

## Troubleshooting

### Common Issues

**Connection Refused (127.0.0.1:3001)**
- Cause: Docker container cannot reach localhost
- Fix: Use `host.docker.internal:3001` or container name

**Invalid Service Key (403)**
- Cause: Mismatched `SERVICE_API_KEY` between gateway and backend
- Fix: Verify both have exact same key value

**Guardrail Not Found (404)**
- Cause: Guardrail ID doesn't exist in database
- Fix: Verify guardrail was created in million UI and check ID

**Invalid Guardrail ID Format (400)**
- Cause: ID doesn't match pattern `grd_[8 chars]`
- Fix: Ensure URL is `/grd_xxxxxxxx/path`, not `/guardrail_id/path`

**Storage Panic (nil pointer)**
- Cause: Response body is nil in logging
- Fix: Already fixed - nil check added before dereferencing

**Path Missing Leading Slash**
- Cause: Path extraction bug
- Fix: Already fixed - ensures path starts with `/`

## Performance Considerations

### Current Implementation

**No Caching:**
- Config fetched from backend on every request
- Simple but higher latency (~10-50ms per request)
- Backend database query on every request

**Parallel Execution:**
- Guardrails run concurrently within priority groups
- Reduces total latency vs sequential execution
- CPU-bound guardrails benefit most

### Future Optimizations

**Add Caching (Optional):**
```go
// In-memory cache with TTL
type ConfigCache struct {
    configs map[string]*CachedConfig
    mu      sync.RWMutex
}

type CachedConfig struct {
    config    *client.Guardrail
    expiresAt time.Time
}
```

**Benefits:**
- Reduce backend load
- Lower request latency
- Better performance under high traffic

**Tradeoffs:**
- Stale configs during TTL window
- Memory overhead for cache storage
- Cache invalidation complexity

## Metrics and Monitoring

### Gateway Logs

**Request Flow:**
```
Extracted guardrail ID: grd_abc12345, new path: /v1/chat/completions
Loaded 1 input guardrails and 1 output guardrails for guardrail ID: grd_abc12345
Loaded topic adherence guardrail for input layer
Loaded topic adherence guardrail for output layer
```

**Errors:**
```
Failed to load dynamic guardrails: failed to fetch guardrail config: ...
Input guardrails execution error: ...
Output guardrails execution error: ...
```

### Backend Logs

**Service Auth:**
```
Service authentication not configured (missing SERVICE_API_KEY)
Invalid service key
Service key missing
```

### Recommended Monitoring

**Metrics to Track:**
- Guardrail config fetch latency
- Cache hit/miss ratio (if caching added)
- Guardrail execution latency by type
- Block rate by guardrail type
- Service auth failures

**Alerts:**
- High backend fetch failure rate (> 1%)
- High guardrail execution latency (> 100ms)
- Service key auth failures (potential security issue)

## Security Considerations

### Service Key Management

**Do:**
- Use environment variables or secrets manager
- Rotate keys periodically
- Use different keys per environment (dev/staging/prod)
- Generate cryptographically secure random keys

**Don't:**
- Hardcode keys in source code
- Commit keys to version control
- Share keys across multiple services
- Use weak/predictable keys

### Network Security

**Docker:**
- Use internal networks (not host network)
- Restrict container-to-container communication
- Use service discovery instead of IP addresses

**Production:**
- Keep backend API internal (no public internet)
- Use VPC networking or private subnets
- Enable TLS for backend communication
- Implement rate limiting on backend endpoint

### Data Privacy

**Guardrail Configs:**
- Consider sensitivity of config data
- Audit who can create/modify guardrails
- Log all config fetches for audit trail
- Implement RBAC in million UI

## Guardrails Metadata Endpoint

### Overview

The gateway exposes a metadata endpoint that returns a list of all supported guardrail types with their configuration parameters. This allows the frontend to dynamically render the guardrail selection UI without hardcoding the list of available guardrails.

### Endpoint: GET /v1/guardrails/supported

**Authentication:** Service API Key (X-Service-Key header)

**Response Format:**
```json
{
  "success": true,
  "data": [
    {
      "type": "content_moderation",
      "name": "Content Moderation",
      "description": "Detects and blocks harmful content using OpenAI's moderation API",
      "icon": "Shield",
      "configurable_parameters": [
        {
          "name": "block_on_flag",
          "type": "boolean",
          "description": "Block requests when content is flagged",
          "default": true
        },
        {
          "name": "categories",
          "type": "array",
          "description": "Specific categories to check",
          "default": [],
          "options": ["hate", "violence", "sexual", "self-harm", "harassment"]
        }
      ],
      "status": "active"
    },
    {
      "type": "topic_adherence",
      "name": "Topic Adherence",
      "description": "Ensures conversations stay within specified topics",
      "icon": "Target",
      "configurable_parameters": [
        {
          "name": "topics",
          "type": "array",
          "description": "List of allowed topics",
          "default": []
        }
      ],
      "status": "active"
    }
  ]
}
```

### Configuration File

**Location:** `configs/guardrails.yaml`

The metadata is stored in a YAML file that serves as the single source of truth for available guardrails:

```yaml
guardrails:
  - type: content_moderation
    name: Content Moderation
    description: Detects and blocks harmful content using OpenAI's moderation API
    icon: Shield
    configurable_parameters:
      - name: block_on_flag
        type: boolean
        description: Block requests when content is flagged
        default: true
      - name: categories
        type: array
        description: Specific categories to check
        default: []
        options:
          - hate
          - violence
          - sexual
          - self-harm
          - harassment
    status: active

  - type: topic_adherence
    name: Topic Adherence
    description: Ensures conversations stay within specified topics
    icon: Target
    configurable_parameters:
      - name: topics
        type: array
        description: List of allowed topics
        default: []
    status: active

  - type: prompt_injection
    name: Prompt Injection Detection
    description: Detects and blocks potential prompt injection attacks
    icon: ShieldAlert
    configurable_parameters:
      - name: sensitivity
        type: string
        description: Detection sensitivity level
        default: medium
        options:
          - low
          - medium
          - high
    status: placeholder

  - type: pii_filter
    name: PII Filter
    description: Detects and redacts personally identifiable information
    icon: Lock
    configurable_parameters:
      - name: pii_types
        type: array
        description: Types of PII to detect
        default: []
        options:
          - email
          - phone
          - ssn
          - credit_card
    status: placeholder
```

### Implementation Details

**Handler:** `internal/handlers/guardrails_metadata.go`
- Loads YAML file on startup via `LoadGuardrailsMetadata()`
- Caches metadata in memory (`cachedGuardrails` variable)
- Returns cached data on every request (no database access)
- Returns 500 if metadata not loaded

**Main.go Integration:**
```go
// Load guardrails metadata on startup
if err := handlers.LoadGuardrailsMetadata("configs/guardrails.yaml"); err != nil {
    log.Fatalf("Failed to load guardrails metadata: %v", err)
}
log.Println("✅ Guardrails metadata loaded successfully")
```

**Router Registration:**
```go
// Add guardrails metadata endpoint with service auth
mux.Handle("/v1/guardrails/supported", middleware.ServiceAuth(http.HandlerFunc(handlers.GetSupportedGuardrailsHandler)))
```

### Middleware Fix: Skip Paths

The `ExtractGuardrailID` middleware was updated to skip certain paths that don't require guardrail ID extraction:

**File:** `internal/middleware/middleware.go`

```go
func ExtractGuardrailID(next http.Handler) http.Handler {
    return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
        path := r.URL.Path

        // Skip guardrail ID extraction for specific endpoints
        skipPaths := []string{"/health", "/status", "/metrics", "/v1/guardrails/supported"}
        for _, skipPath := range skipPaths {
            if path == skipPath {
                next.ServeHTTP(w, r)
                return
            }
        }

        // Check if path starts with /grd_
        if !strings.HasPrefix(path, "/grd_") {
            http.Error(w, "Missing guardrail ID in URL path", http.StatusBadRequest)
            return
        }
        // ... rest of extraction logic
    })
}
```

**Why This Fix Was Needed:**
- The middleware runs on all requests in the global chain
- `/v1/guardrails/supported` doesn't have a guardrail ID prefix
- Without the skip list, it would return 400 "Missing guardrail ID in URL path"
- The fix allows specific endpoints to bypass guardrail ID validation

### Frontend Integration Flow

```
1. Frontend loads wizard page:
   - Calls: GET /api/v1/guardrails/metadata
   - Backend authenticates user with JWT

2. Backend proxies to gateway:
   - Calls: GET /v1/guardrails/supported
   - Adds X-Service-Key header
   - Caches response for 5 minutes

3. Gateway returns metadata:
   - Reads from in-memory cache (loaded from YAML)
   - Returns list of guardrails with icons and parameters

4. Frontend renders dynamically:
   - Maps over guardrails array
   - Loads Lucide icons by name string
   - Displays configurable parameters
   - Builds form based on parameter types
```

### Backend Caching Layer

**File:** `server/src/routes/guardrailsMetadata.ts`

```typescript
// Cache for guardrail metadata (5 minute TTL)
let cachedMetadata: GuardrailMetadata[] | null = null;
let cacheExpiry: number = 0;
const CACHE_TTL = 5 * 60 * 1000; // 5 minutes

router.get('/metadata', authenticateToken, async (req: Request, res: Response) => {
  // Check cache
  const now = Date.now();
  if (cachedMetadata && now < cacheExpiry) {
    return res.json({
      success: true,
      data: cachedMetadata,
      cached: true
    });
  }

  // Fetch from gateway
  const metadata = await gatewayClient.getSupportedGuardrails();

  // Update cache
  cachedMetadata = metadata;
  cacheExpiry = now + CACHE_TTL;

  res.json({
    success: true,
    data: metadata,
    cached: false
  });
});
```

**Benefits of Backend Caching:**
- Reduces load on gateway
- Faster response times for frontend
- 5-minute TTL balances freshness vs performance
- Gateway data rarely changes (only when YAML updated)

### Docker Deployment

**YAML File Included:**
The Dockerfile copies the entire `configs/` directory:

```dockerfile
# Copy configs from builder stage
COPY --from=builder /app/configs ./configs
```

This ensures `configs/guardrails.yaml` is available at runtime when the container loads the metadata.

**Startup Sequence:**
1. Container starts and runs `./gateway`
2. Main.go calls `LoadGuardrailsMetadata("configs/guardrails.yaml")`
3. YAML parsed and cached in memory
4. Server starts accepting requests
5. Metadata endpoint returns cached data

### Adding New Guardrail Types

To add a new guardrail type to the metadata:

1. **Update YAML:** Add new entry to `configs/guardrails.yaml`
```yaml
- type: my_new_guardrail
  name: My New Guardrail
  description: Description of what it does
  icon: IconName  # Lucide React icon name
  configurable_parameters:
    - name: param_name
      type: string
      description: Parameter description
      default: default_value
  status: active  # or "placeholder"
```

2. **Rebuild Docker Image:** The new metadata will be included automatically
```bash
docker build --platform linux/amd64 -t gateway:latest .
```

3. **Restart Container:** New metadata will be loaded on startup

4. **Frontend Auto-Updates:** No frontend code changes needed - UI will render new type

### Status Field

The `status` field indicates guardrail implementation status:

- **active:** Fully implemented and ready to use
- **placeholder:** UI mockup only, not yet implemented in gateway

Frontend can use this to:
- Show "Coming Soon" badges on placeholders
- Disable selection of placeholder guardrails
- Filter to show only active guardrails

### Icon System

Icons use Lucide React icon names as strings:
- **Shield:** Content moderation
- **Target:** Topic adherence
- **ShieldAlert:** Prompt injection
- **Lock:** PII filter

Frontend dynamically loads icons:
```typescript
import * as LucideIcons from 'lucide-react';

const getIconByName = (iconName: string): LucideIcon => {
    const Icon = (LucideIcons as any)[iconName];
    return Icon || LucideIcons.Shield; // Default fallback
};
```

This allows adding new guardrails with different icons without code changes.

## Future Enhancements

### Short Term
1. Implement remaining guardrail types (content_moderation, prompt_injection, pii_filter)
2. Add config caching with configurable TTL
3. Support custom priority values per guardrail
4. Add guardrail-level timeout configuration
5. Add guardrail metadata versioning (track schema changes)

### Medium Term
1. Support multiple guardrails of same type with different configs
2. Add A/B testing for guardrail configurations
3. Implement guardrail versioning (rollback support)
4. Add real-time config updates via webhooks
5. Add metadata validation endpoint (validate custom guardrails)
6. Support guardrail dependencies (e.g., PII filter requires content moderation)

### Long Term
1. Support custom guardrail plugins (user-defined logic)
2. Machine learning-based guardrails
3. Cross-request context (session-aware guardrails)
4. Distributed guardrail execution (microservices)
5. Guardrail marketplace (share custom guardrails)
6. Auto-generate frontend forms from parameter schemas
