#!/bin/bash

# Flash Gateway - AWS App Runner Deployment Script
# This script automates the deployment of Flash Gateway to AWS App Runner
#
# Prerequisites:
# - AWS CLI installed and configured
# - Docker installed and running
# - ECR repository created
# - App Runner service created (or use --create flag)
#
# Usage:
#   ./scripts/deploy-to-apprunner.sh [OPTIONS]
#
# Options:
#   --create          Create a new App Runner service (first time only)
#   --region REGION   AWS region (default: us-east-1)
#   --service NAME    App Runner service name (default: flash-gateway)
#   --help            Show this help message

set -e  # Exit on error

# =============================================================================
# Configuration
# =============================================================================

# Default values
AWS_REGION="${AWS_REGION:-ap-south-1}"
SERVICE_NAME="flash-gateway"
ECR_REPO_NAME="flash-gateway"
CREATE_SERVICE=false
IMAGE_TAG="latest"
PLATFORM="linux/amd64"  # Force amd64 for App Runner compatibility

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
Flash Gateway - AWS App Runner Deployment Script

Usage:
  ./scripts/deploy-to-apprunner.sh [OPTIONS]

Options:
  --create          Create a new App Runner service (first time only)
  --region REGION   AWS region (default: ap-south-1)
  --service NAME    App Runner service name (default: flash-gateway)
  --repo NAME       ECR repository name (default: flash-gateway)
  --tag TAG         Docker image tag (default: latest)
  --help            Show this help message

Examples:
  # Deploy to existing service
  ./scripts/deploy-to-apprunner.sh

  # Create new service and deploy
  ./scripts/deploy-to-apprunner.sh --create

  # Deploy to specific region
  ./scripts/deploy-to-apprunner.sh --region us-west-2

Environment Variables:
  AWS_REGION        AWS region (can also use --region flag)
  AWS_ACCOUNT_ID    AWS account ID (auto-detected if not set)

EOF
    exit 0
}

# =============================================================================
# Parse Arguments
# =============================================================================

while [[ $# -gt 0 ]]; do
    case $1 in
        --create)
            CREATE_SERVICE=true
            shift
            ;;
        --region)
            AWS_REGION="$2"
            shift 2
            ;;
        --service)
            SERVICE_NAME="$2"
            shift 2
            ;;
        --repo)
            ECR_REPO_NAME="$2"
            shift 2
            ;;
        --tag)
            IMAGE_TAG="$2"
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

# Check if AWS CLI is installed
if ! command -v aws &> /dev/null; then
    print_error "AWS CLI not found. Please install it first."
    exit 1
fi

# Check if Docker is installed
if ! command -v docker &> /dev/null; then
    print_error "Docker not found. Please install it first."
    exit 1
fi

# Check if Docker is running
if ! docker info &> /dev/null; then
    print_error "Docker daemon is not running. Please start Docker."
    exit 1
fi

# Get AWS account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text 2>/dev/null)
if [ -z "$AWS_ACCOUNT_ID" ]; then
    print_error "Failed to get AWS account ID. Check your AWS credentials."
    exit 1
fi

print_success "Pre-flight checks passed"
print_info "AWS Account: $AWS_ACCOUNT_ID"
print_info "AWS Region: $AWS_REGION"
print_info "Service Name: $SERVICE_NAME"

# =============================================================================
# ECR Repository Setup
# =============================================================================

ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"

print_info "Checking ECR repository..."

# Check if ECR repository exists, create if not
if ! aws ecr describe-repositories --repository-names "$ECR_REPO_NAME" --region "$AWS_REGION" &> /dev/null; then
    print_warning "ECR repository not found. Creating..."
    aws ecr create-repository \
        --repository-name "$ECR_REPO_NAME" \
        --region "$AWS_REGION" \
        --image-scanning-configuration scanOnPush=true \
        --encryption-configuration encryptionType=AES256
    print_success "ECR repository created: $ECR_REPO_NAME"
else
    print_success "ECR repository exists: $ECR_REPO_NAME"
fi

# =============================================================================
# Docker Build and Push
# =============================================================================

# Generate timestamp for versioning
TIMESTAMP_TAG=$(date +%Y%m%d-%H%M%S)

print_info "Building Docker image for linux/amd64 platform..."
print_warning "This may take longer on Apple Silicon (M1/M2) due to cross-compilation"

# Build for linux/amd64 (required for App Runner)
docker build --platform "$PLATFORM" -t "$ECR_REPO_NAME:$IMAGE_TAG" .

print_success "Docker image built successfully for $PLATFORM"

# Verify the built image exists
if ! docker images "$ECR_REPO_NAME:$IMAGE_TAG" | grep -q "$IMAGE_TAG"; then
    print_error "Built image not found: $ECR_REPO_NAME:$IMAGE_TAG"
    print_info "Available images:"
    docker images "$ECR_REPO_NAME"
    exit 1
fi

# Tag image for ECR
print_info "Tagging images: $IMAGE_TAG and $TIMESTAMP_TAG"
docker tag "$ECR_REPO_NAME:$IMAGE_TAG" "$ECR_URI:$IMAGE_TAG"
docker tag "$ECR_REPO_NAME:$IMAGE_TAG" "$ECR_URI:$TIMESTAMP_TAG"

# Verify tags were created
print_info "Verifying tags..."
if ! docker images "$ECR_URI" | grep -q "$IMAGE_TAG"; then
    print_error "Failed to tag image with $IMAGE_TAG"
    exit 1
fi

if ! docker images "$ECR_URI" | grep -q "$TIMESTAMP_TAG"; then
    print_error "Failed to tag image with $TIMESTAMP_TAG"
    exit 1
fi

print_success "Image tags verified successfully"

print_info "Logging in to ECR..."
aws ecr get-login-password --region "$AWS_REGION" | docker login --username AWS --password-stdin "$ECR_URI"

print_info "Pushing images to ECR..."
docker push "$ECR_URI:$IMAGE_TAG"
docker push "$ECR_URI:$TIMESTAMP_TAG"

print_success "Images pushed to ECR:"
print_success "  - $ECR_URI:$IMAGE_TAG"
print_success "  - $ECR_URI:$TIMESTAMP_TAG"

# =============================================================================
# App Runner Service Deployment
# =============================================================================

if [ "$CREATE_SERVICE" = true ]; then
    print_info "Creating new App Runner service..."

    # Check if service already exists
    if aws apprunner describe-service --service-arn "arn:aws:apprunner:${AWS_REGION}:${AWS_ACCOUNT_ID}:service/${SERVICE_NAME}" --region "$AWS_REGION" &> /dev/null; then
        print_error "Service already exists. Remove --create flag to update existing service."
        exit 1
    fi

    print_warning "⚠️  You need to manually create the App Runner service via AWS Console or CLI"
    print_warning "⚠️  Use the following ECR image URI: $ECR_URI:$IMAGE_TAG"
    print_warning "⚠️  Remember to set environment variables:"
    print_warning "     - DATABASE_URL (RDS connection string)"
    print_warning "     - OPENAI_API_KEY (if using guardrails)"
    print_info "See docs/DEPLOYMENT.md for detailed instructions"

else
    print_info "Triggering App Runner deployment..."

    # Check if service exists
    if ! aws apprunner describe-service --service-arn "arn:aws:apprunner:${AWS_REGION}:${AWS_ACCOUNT_ID}:service/${SERVICE_NAME}" --region "$AWS_REGION" &> /dev/null; then
        print_error "Service not found. Use --create flag for first deployment."
        print_info "Or create the service manually via AWS Console first."
        exit 1
    fi

    # App Runner automatically detects new images in ECR and redeploys
    # We can optionally force a deployment
    print_info "App Runner will automatically detect the new image and redeploy."
    print_info "You can also manually trigger deployment from the AWS Console."

    # Get service URL
    SERVICE_URL=$(aws apprunner describe-service \
        --service-arn "arn:aws:apprunner:${AWS_REGION}:${AWS_ACCOUNT_ID}:service/${SERVICE_NAME}" \
        --region "$AWS_REGION" \
        --query 'Service.ServiceUrl' \
        --output text 2>/dev/null || echo "")

    if [ -n "$SERVICE_URL" ]; then
        print_success "Service URL: https://$SERVICE_URL"
    fi
fi

# =============================================================================
# Deployment Summary
# =============================================================================

echo ""
print_success "Deployment completed successfully! 🎉"
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📦 Image: $ECR_URI:$IMAGE_TAG"
echo "🌍 Region: $AWS_REGION"
echo "🚀 Service: $SERVICE_NAME"
if [ -n "$SERVICE_URL" ]; then
    echo "🔗 URL: https://$SERVICE_URL"
    echo ""
    echo "Test endpoints:"
    echo "  curl https://$SERVICE_URL/health"
    echo "  curl https://$SERVICE_URL/status"
fi
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

print_info "Next steps:"
echo "  1. Verify deployment in AWS Console"
echo "  2. Check service logs for any errors"
echo "  3. Test API endpoints"
echo "  4. Monitor service metrics"
echo ""
