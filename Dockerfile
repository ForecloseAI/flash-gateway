# Build stage
FROM golang:1.20-alpine AS builder

WORKDIR /app

# Install build dependencies
RUN apk add --no-cache git

# Copy go mod files
COPY go.mod go.sum ./
RUN go mod download

# Copy source code
COPY . .

# Build the application with optimizations
RUN CGO_ENABLED=0 GOOS=linux go build \
    -a -installsuffix cgo \
    -ldflags="-w -s" \
    -o gateway cmd/server/main.go

# Runtime stage
FROM alpine:latest

# Install runtime dependencies and create non-root user
RUN apk --no-cache add ca-certificates postgresql-client wget && \
    addgroup -g 1000 gateway && \
    adduser -D -u 1000 -G gateway gateway

WORKDIR /home/gateway

# Copy the binary from builder stage
COPY --from=builder /app/gateway .
COPY --from=builder /app/configs ./configs
COPY --from=builder /app/migrations ./migrations

# Create data directory and set permissions
RUN mkdir -p /home/gateway/data && \
    chown -R gateway:gateway /home/gateway

# Switch to non-root user
USER gateway

# Expose port (will be overridden by App Runner)
EXPOSE 8080

# Health check for App Runner and container orchestration
HEALTHCHECK --interval=30s --timeout=3s --start-period=5s --retries=3 \
    CMD wget --no-verbose --tries=1 --spider http://localhost:8080/health || exit 1

# Use production config by default, can be overridden via CONFIG_FILE env var
ENV CONFIG_FILE=configs/providers.production.yaml

# Command to run
CMD ["sh", "-c", "./gateway -config ${CONFIG_FILE:-configs/providers.production.yaml}"]