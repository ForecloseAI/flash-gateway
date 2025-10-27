#!/bin/bash

# Flash Gateway - RDS Database Migration Script
# This script runs database migrations on an RDS PostgreSQL instance
#
# Prerequisites:
# - PostgreSQL client (psql) installed
# - DATABASE_URL environment variable set OR connection parameters provided
#
# Usage:
#   DATABASE_URL="postgres://..." ./scripts/run-migrations-rds.sh
#   OR
#   ./scripts/run-migrations-rds.sh --host HOST --user USER --database DB

set -e  # Exit on error

# =============================================================================
# Configuration
# =============================================================================

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Migration file path
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MIGRATIONS_DIR="$(cd "$SCRIPT_DIR/../migrations" && pwd)"
SCHEMA_FILE="$MIGRATIONS_DIR/schema.sql"

# =============================================================================
# Helper Functions
# =============================================================================

print_info() {
    echo -e "${BLUE}ℹ️  $1${NC}"
}

print_success() {
    echo -e "${GREEN}✅ $1${NC}"
}

print_warning() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

print_error() {
    echo -e "${RED}❌ $1${NC}"
}

show_help() {
    cat << EOF
Flash Gateway - RDS Database Migration Script

Usage:
  DATABASE_URL="postgres://..." ./scripts/run-migrations-rds.sh
  OR
  ./scripts/run-migrations-rds.sh --host HOST --user USER --database DB [OPTIONS]

Options:
  --host HOST           Database host
  --port PORT           Database port (default: 5432)
  --user USER           Database user
  --password PASS       Database password
  --database DB         Database name
  --ssl-mode MODE       SSL mode (default: require)
  --help                Show this help message

Environment Variables:
  DATABASE_URL          Full PostgreSQL connection string
                        Format: postgres://user:pass@host:port/db?sslmode=require

Examples:
  # Using DATABASE_URL
  DATABASE_URL="postgres://gateway:pass@db.amazonaws.com:5432/gateway?sslmode=require" \\
    ./scripts/run-migrations-rds.sh

  # Using individual parameters
  ./scripts/run-migrations-rds.sh \\
    --host my-db.rds.amazonaws.com \\
    --user gateway \\
    --password mypassword \\
    --database gateway

  # Read from credentials file
  DATABASE_URL=\$(grep DATABASE_URL rds-credentials-*.txt | cut -d' ' -f2) \\
    ./scripts/run-migrations-rds.sh

EOF
    exit 0
}

# =============================================================================
# Parse Arguments
# =============================================================================

DB_HOST=""
DB_PORT="5432"
DB_USER=""
DB_PASSWORD=""
DB_NAME=""
SSL_MODE="require"

while [[ $# -gt 0 ]]; do
    case $1 in
        --host)
            DB_HOST="$2"
            shift 2
            ;;
        --port)
            DB_PORT="$2"
            shift 2
            ;;
        --user)
            DB_USER="$2"
            shift 2
            ;;
        --password)
            DB_PASSWORD="$2"
            shift 2
            ;;
        --database)
            DB_NAME="$2"
            shift 2
            ;;
        --ssl-mode)
            SSL_MODE="$2"
            shift 2
            ;;
        --help)
            show_help
            ;;
        *)
            print_error "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# =============================================================================
# Pre-flight Checks
# =============================================================================

print_info "Running pre-flight checks..."

# Check if psql is installed
if ! command -v psql &> /dev/null; then
    print_error "PostgreSQL client (psql) not found. Please install it first."
    print_info "macOS: brew install postgresql@15"
    print_info "Ubuntu: sudo apt-get install postgresql-client"
    exit 1
fi

# Check if migration file exists
if [ ! -f "$SCHEMA_FILE" ]; then
    print_error "Migration file not found: $SCHEMA_FILE"
    exit 1
fi

print_success "Pre-flight checks passed"

# =============================================================================
# Build Connection String
# =============================================================================

if [ -n "$DATABASE_URL" ]; then
    # Use DATABASE_URL if provided
    print_info "Using DATABASE_URL from environment"
    PSQL_CMD="psql \"$DATABASE_URL\""
else
    # Build connection string from individual parameters
    if [ -z "$DB_HOST" ] || [ -z "$DB_USER" ] || [ -z "$DB_NAME" ]; then
        print_error "Missing required connection parameters"
        print_info "Provide either DATABASE_URL or --host, --user, and --database"
        show_help
    fi

    print_info "Building connection string from parameters"

    # Set PGPASSWORD environment variable for password authentication
    if [ -n "$DB_PASSWORD" ]; then
        export PGPASSWORD="$DB_PASSWORD"
    else
        print_warning "No password provided. You may be prompted for password."
    fi

    PSQL_CMD="psql -h $DB_HOST -p $DB_PORT -U $DB_USER -d $DB_NAME"

    # Add SSL mode if specified
    if [ "$SSL_MODE" != "disable" ]; then
        export PGSSLMODE="$SSL_MODE"
    fi
fi

# =============================================================================
# Test Database Connection
# =============================================================================

print_info "Testing database connection..."

if ! eval "$PSQL_CMD -c 'SELECT version();'" > /dev/null 2>&1; then
    print_error "Failed to connect to database"
    print_info "Please check your connection parameters and try again"
    exit 1
fi

print_success "Database connection successful"

# Get PostgreSQL version
PG_VERSION=$(eval "$PSQL_CMD -t -c 'SELECT version();'" | head -n1 | awk '{print $2}')
print_info "PostgreSQL version: $PG_VERSION"

# =============================================================================
# Check Migration Status
# =============================================================================

print_info "Checking migration status..."

# Check if request_logs table exists
TABLE_EXISTS=$(eval "$PSQL_CMD -t -c \"SELECT EXISTS (
    SELECT FROM information_schema.tables
    WHERE table_schema = 'public'
    AND table_name = 'request_logs'
);\"" | tr -d ' ')

if [ "$TABLE_EXISTS" = "t" ]; then
    print_warning "Database schema already exists"

    # Check table count
    TABLE_COUNT=$(eval "$PSQL_CMD -t -c \"SELECT count(*) FROM information_schema.tables
        WHERE table_schema = 'public'
        AND table_name IN ('request_logs', 'guardrail_metrics');\"" | tr -d ' ')

    print_info "Found $TABLE_COUNT existing tables"

    echo ""
    read -p "Do you want to continue anyway? This may fail if schema is up-to-date. (y/N) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        print_info "Migration cancelled"
        exit 0
    fi
fi

# =============================================================================
# Run Migrations
# =============================================================================

print_info "Running database migrations..."
print_warning "This may take a minute..."

# Run the schema migration
if ! eval "$PSQL_CMD -f \"$SCHEMA_FILE\"" 2>&1 | tee /tmp/migration-output.log; then
    print_error "Migration failed"
    print_info "Check /tmp/migration-output.log for details"
    exit 1
fi

print_success "Migrations executed successfully"

# =============================================================================
# Verify Migration
# =============================================================================

print_info "Verifying migration..."

# Count tables
TABLE_COUNT=$(eval "$PSQL_CMD -t -c \"SELECT count(*) FROM information_schema.tables
    WHERE table_schema = 'public'
    AND table_name IN ('request_logs', 'guardrail_metrics');\"" | tr -d ' ')

# Count views
VIEW_COUNT=$(eval "$PSQL_CMD -t -c \"SELECT count(*) FROM information_schema.views
    WHERE table_schema = 'public'
    AND table_name IN ('recent_request_logs', 'guardrail_performance_summary',
                       'recent_guardrail_failures', 'guardrail_response_overrides');\"" | tr -d ' ')

# Count indexes
INDEX_COUNT=$(eval "$PSQL_CMD -t -c \"SELECT count(*) FROM pg_indexes
    WHERE schemaname = 'public'
    AND tablename IN ('request_logs', 'guardrail_metrics');\"" | tr -d ' ')

echo ""
print_success "Migration verification:"
echo "  Tables:  $TABLE_COUNT/2 (expected)"
echo "  Views:   $VIEW_COUNT/4 (expected)"
echo "  Indexes: $INDEX_COUNT (created)"
echo ""

if [ "$TABLE_COUNT" = "2" ] && [ "$VIEW_COUNT" = "4" ]; then
    print_success "All database objects created successfully! 🎉"
else
    print_warning "Some objects may be missing. Please review the migration output."
fi

# =============================================================================
# Display Summary
# =============================================================================

echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📊 Migration Summary"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
echo "Tables created:"
echo "  • request_logs       - Main request logging table"
echo "  • guardrail_metrics  - Guardrail execution metrics"
echo ""
echo "Views created:"
echo "  • recent_request_logs           - Last 24h requests"
echo "  • guardrail_performance_summary - Guardrail stats"
echo "  • recent_guardrail_failures     - Recent failures"
echo "  • guardrail_response_overrides  - Blocked responses"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

print_info "Next steps:"
echo "  1. Deploy Flash Gateway to App Runner"
echo "  2. Configure DATABASE_URL in App Runner environment"
echo "  3. Test the gateway endpoints"
echo "  4. Monitor request logs in the database"
echo ""

print_success "Database is ready for Flash Gateway! 🚀"
echo ""
