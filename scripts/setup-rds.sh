#!/bin/bash

# Flash Gateway - RDS PostgreSQL Setup Script
# This script creates and configures an RDS PostgreSQL instance for Flash Gateway
#
# Prerequisites:
# - AWS CLI installed and configured
# - Appropriate IAM permissions for RDS operations
#
# Usage:
#   ./scripts/setup-rds.sh [OPTIONS]
#
# Options:
#   --region REGION       AWS region (default: us-east-1)
#   --db-name NAME        Database name (default: gateway)
#   --username USER       Master username (default: gateway)
#   --instance-id ID      RDS instance identifier (default: flash-gateway-db)
#   --free-tier           Use free tier eligible instance (db.t4g.micro)
#   --help                Show this help message

set -e  # Exit on error

# =============================================================================
# Configuration
# =============================================================================

# Default values
AWS_REGION="${AWS_REGION:-ap-south-1}"
DB_INSTANCE_ID="flash-gateway-db"
DB_NAME="gateway"
DB_USERNAME="gateway"
DB_PORT=5432
INSTANCE_CLASS="db.t4g.micro"  # Free tier eligible
ALLOCATED_STORAGE=20  # GB (minimum for free tier)
ENGINE_VERSION="15"  # Use latest minor version of PostgreSQL 15.x
FREE_TIER=true

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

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
Flash Gateway - RDS PostgreSQL Setup Script

Usage:
  ./scripts/setup-rds.sh [OPTIONS]

Options:
  --region REGION       AWS region (default: ap-south-1)
  --db-name NAME        Database name (default: gateway)
  --username USER       Master username (default: gateway)
  --instance-id ID      RDS instance identifier (default: flash-gateway-db)
  --free-tier           Use free tier eligible instance (default: true)
  --help                Show this help message

Examples:
  # Create with defaults (free tier in Mumbai)
  ./scripts/setup-rds.sh

  # Create in specific region
  ./scripts/setup-rds.sh --region ap-southeast-1

  # Custom database name and username
  ./scripts/setup-rds.sh --db-name mydb --username admin

Environment Variables:
  AWS_REGION            AWS region (can also use --region flag)

EOF
    exit 0
}

# Generate random password
generate_password() {
    # Generate a 20-character password with letters, numbers, and safe symbols
    openssl rand -base64 20 | tr -dc 'a-zA-Z0-9!@#$%^&*' | head -c 20
}

# =============================================================================
# Parse Arguments
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --region)
            AWS_REGION="$2"
            shift 2
            ;;
        --db-name)
            DB_NAME="$2"
            shift 2
            ;;
        --username)
            DB_USERNAME="$2"
            shift 2
            ;;
        --instance-id)
            DB_INSTANCE_ID="$2"
            shift 2
            ;;
        --free-tier)
            FREE_TIER=true
            shift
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

# Check if AWS CLI is installed
if ! command -v aws &> /dev/null; then
    print_error "AWS CLI not found. Please install it first."
    exit 1
fi

# Get AWS account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
if [ -z "$AWS_ACCOUNT_ID" ]; then
    print_error "Failed to get AWS account ID. Check your AWS credentials."
    exit 1
fi

print_success "Pre-flight checks passed"

# =============================================================================
# Verify PostgreSQL Version Availability
# =============================================================================

print_info "Verifying PostgreSQL version availability in $AWS_REGION..."

# Get available PostgreSQL versions
AVAILABLE_VERSIONS=$(aws rds describe-db-engine-versions \
    --engine postgres \
    --engine-version "$ENGINE_VERSION" \
    --region "$AWS_REGION" \
    --query 'DBEngineVersions[*].EngineVersion' \
    --output text 2>/dev/null | head -n1)

if [ -z "$AVAILABLE_VERSIONS" ]; then
    print_warning "Specified version $ENGINE_VERSION not found. Checking for latest PostgreSQL 15.x..."

    # Try to get latest PostgreSQL 15.x version
    LATEST_VERSION=$(aws rds describe-db-engine-versions \
        --engine postgres \
        --query 'DBEngineVersions[?starts_with(EngineVersion, `15.`)].EngineVersion' \
        --region "$AWS_REGION" \
        --output text 2>/dev/null | tr '\t' '\n' | sort -V | tail -n1)

    if [ -n "$LATEST_VERSION" ]; then
        print_info "Using latest available version: $LATEST_VERSION"
        ENGINE_VERSION="$LATEST_VERSION"
    else
        print_error "No PostgreSQL 15.x versions available in $AWS_REGION"
        print_info "Available PostgreSQL versions:"
        aws rds describe-db-engine-versions \
            --engine postgres \
            --region "$AWS_REGION" \
            --query 'DBEngineVersions[*].EngineVersion' \
            --output table | head -n 20
        exit 1
    fi
else
    print_success "PostgreSQL version $ENGINE_VERSION is available"
fi

# =============================================================================
# Generate Master Password
# =============================================================================

print_info "Generating secure master password..."
DB_PASSWORD=$(generate_password)

if [ -z "$DB_PASSWORD" ]; then
    print_error "Failed to generate password"
    exit 1
fi

print_success "Password generated successfully"

# =============================================================================
# Check if Instance Exists
# =============================================================================

print_info "Checking if RDS instance exists..."

if aws rds describe-db-instances \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --region "$AWS_REGION" &> /dev/null; then
    print_error "RDS instance '$DB_INSTANCE_ID' already exists!"
    print_info "To use existing instance, get connection details with:"
    print_info "  aws rds describe-db-instances --db-instance-identifier $DB_INSTANCE_ID --region $AWS_REGION"
    exit 1
fi

# =============================================================================
# Create Security Group
# =============================================================================

print_info "Creating security group for RDS..."

# Get default VPC ID
VPC_ID=$(aws ec2 describe-vpcs \
    --filters "Name=isDefault,Values=true" \
    --query 'Vpcs[0].VpcId' \
    --output text \
    --region "$AWS_REGION")

if [ "$VPC_ID" == "None" ] || [ -z "$VPC_ID" ]; then
    print_error "No default VPC found. Please create a VPC first."
    exit 1
fi

print_info "Using VPC: $VPC_ID"

# Create security group
SG_NAME="flash-gateway-rds-sg"
SG_ID=$(aws ec2 create-security-group \
    --group-name "$SG_NAME" \
    --description "Security group for Flash Gateway RDS instance" \
    --vpc-id "$VPC_ID" \
    --region "$AWS_REGION" \
    --query 'GroupId' \
    --output text 2>/dev/null || \
    aws ec2 describe-security-groups \
        --filters "Name=group-name,Values=$SG_NAME" "Name=vpc-id,Values=$VPC_ID" \
        --query 'SecurityGroups[0].GroupId' \
        --output text \
        --region "$AWS_REGION")

print_success "Security group: $SG_ID"

# Add inbound rule for PostgreSQL (from anywhere - you may want to restrict this)
print_warning "Adding inbound rule for PostgreSQL (0.0.0.0/0 - consider restricting!)"
aws ec2 authorize-security-group-ingress \
    --group-id "$SG_ID" \
    --protocol tcp \
    --port 5432 \
    --cidr 0.0.0.0/0 \
    --region "$AWS_REGION" 2>/dev/null || true

# =============================================================================
# Create RDS Instance
# =============================================================================

print_info "Creating RDS PostgreSQL instance..."
print_info "This may take 5-10 minutes..."

aws rds create-db-instance \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --db-instance-class "$INSTANCE_CLASS" \
    --engine postgres \
    --engine-version "$ENGINE_VERSION" \
    --master-username "$DB_USERNAME" \
    --master-user-password "$DB_PASSWORD" \
    --allocated-storage "$ALLOCATED_STORAGE" \
    --db-name "$DB_NAME" \
    --vpc-security-group-ids "$SG_ID" \
    --backup-retention-period 7 \
    --port "$DB_PORT" \
    --no-multi-az \
    --storage-type gp2 \
    --publicly-accessible \
    --storage-encrypted \
    --enable-cloudwatch-logs-exports '["postgresql"]' \
    --region "$AWS_REGION" \
    --tags Key=Name,Value="Flash Gateway Database" Key=Project,Value="Flash Gateway" \
    > /dev/null

print_success "RDS instance creation initiated"

# =============================================================================
# Wait for Instance to be Available
# =============================================================================

print_info "Waiting for RDS instance to become available..."
print_warning "This typically takes 5-10 minutes. Please be patient..."

aws rds wait db-instance-available \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --region "$AWS_REGION"

print_success "RDS instance is now available!"

# =============================================================================
# Get Instance Details
# =============================================================================

print_info "Retrieving instance details..."

DB_ENDPOINT=$(aws rds describe-db-instances \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --region "$AWS_REGION" \
    --query 'DBInstances[0].Endpoint.Address' \
    --output text)

DB_PORT=$(aws rds describe-db-instances \
    --db-instance-identifier "$DB_INSTANCE_ID" \
    --region "$AWS_REGION" \
    --query 'DBInstances[0].Endpoint.Port' \
    --output text)

# =============================================================================
# Output Configuration
# =============================================================================

echo ""
print_success "RDS PostgreSQL setup completed successfully! 🎉"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📝 Database Configuration"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "Instance ID:       $DB_INSTANCE_ID"
echo "Endpoint:          $DB_ENDPOINT"
echo "Port:              $DB_PORT"
echo "Database Name:     $DB_NAME"
echo "Master Username:   $DB_USERNAME"
echo "Master Password:   $DB_PASSWORD"
echo "Region:            $AWS_REGION"
echo "Instance Class:    $INSTANCE_CLASS"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "🔗 Connection String (DATABASE_URL)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""
DATABASE_URL="postgres://${DB_USERNAME}:${DB_PASSWORD}@${DB_ENDPOINT}:${DB_PORT}/${DB_NAME}?sslmode=require"
echo "$DATABASE_URL"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

print_warning "⚠️  IMPORTANT: Save these credentials securely!"
print_warning "⚠️  The password will not be shown again."
echo ""

# Save to file
CREDS_FILE="rds-credentials-${DB_INSTANCE_ID}.txt"
cat > "$CREDS_FILE" << EOF
Flash Gateway - RDS Credentials
Generated: $(date)

Instance ID:       $DB_INSTANCE_ID
Endpoint:          $DB_ENDPOINT
Port:              $DB_PORT
Database Name:     $DB_NAME
Master Username:   $DB_USERNAME
Master Password:   $DB_PASSWORD
Region:            $AWS_REGION

DATABASE_URL (for App Runner):
$DATABASE_URL

IMPORTANT: Delete this file after securely storing credentials!
EOF

print_success "Credentials saved to: $CREDS_FILE"
print_warning "Delete this file after saving credentials to a secure location!"
echo ""

print_info "Next steps:"
echo "  1. Run migrations: ./scripts/run-migrations-rds.sh"
echo "  2. Add DATABASE_URL to App Runner environment variables"
echo "  3. Deploy your application: ./scripts/deploy-to-apprunner.sh"
echo ""

# =============================================================================
# Cost Estimate
# =============================================================================

if [ "$FREE_TIER" = true ]; then
    print_info "💰 Cost Estimate (Free Tier):"
    echo "  First 12 months: FREE (750 hours/month of db.t4g.micro)"
    echo "  After 12 months: ~\$12-15/month"
else
    print_warning "💰 This instance is NOT free tier eligible"
fi

echo ""
