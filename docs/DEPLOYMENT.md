# Flash Gateway - AWS Deployment Guide

Complete guide for deploying Flash Gateway to AWS using App Runner and RDS PostgreSQL.

## Table of Contents

- [Overview](#overview)
- [Architecture](#architecture)
- [Cost Estimate](#cost-estimate)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [Detailed Deployment Steps](#detailed-deployment-steps)
- [Environment Variables](#environment-variables)
- [Troubleshooting](#troubleshooting)
- [Monitoring & Maintenance](#monitoring--maintenance)
- [Scaling](#scaling)

---

## Overview

This deployment uses:
- **AWS App Runner**: Fully managed container service (~$5-7/month for low traffic)
- **Amazon RDS PostgreSQL**: Managed database (FREE for 12 months with t4g.micro)
- **Amazon ECR**: Container registry (FREE tier: 500 MB storage)
- **Region**: ap-south-1 (Asia Pacific - Mumbai)

**Total Cost**: ~$5-7/month (first year), ~$18-22/month (after free tier expires)

---

## Architecture

```
┌─────────────┐
│   Internet  │
└──────┬──────┘
       │
       │ HTTPS (auto)
       ▼
┌─────────────────────────────────┐
│   AWS App Runner                │
│   ┌─────────────────────────┐   │
│   │  Flash Gateway          │   │
│   │  (Container)            │   │
│   │  - Auto-scaling         │   │
│   │  - Health checks        │   │
│   │  - Zero-downtime deploy │   │
│   └──────────┬──────────────┘   │
└──────────────┼──────────────────┘
               │
               │ SSL/TLS
               ▼
       ┌───────────────┐
       │  Amazon RDS   │
       │  PostgreSQL   │
       │  (db.t4g.micro)│
       └───────────────┘
```

---

## Cost Estimate

### First 12 Months (Free Tier)

| Service | Cost |
|---------|------|
| App Runner (0.5 vCPU, 1 GB) | ~$5-7/month |
| RDS PostgreSQL (db.t4g.micro) | FREE (750 hours/month) |
| ECR (500 MB storage) | FREE |
| Data Transfer (ap-south-1) | ~$0 (<100 req/day) |
| **Total** | **~$5-7/month** |

### After Free Tier (Month 13+)

| Service | Cost |
|---------|------|
| App Runner (0.5 vCPU, 1 GB) | ~$5-7/month |
| RDS PostgreSQL (db.t4g.micro) | ~$12-15/month |
| ECR | ~$0.10/month |
| **Total** | **~$18-22/month** |

---

## Prerequisites

### Local Machine

1. **AWS CLI** (v2.x or higher)
   ```bash
   # macOS
   brew install awscli

   # Linux
   curl "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" -o "awscliv2.zip"
   unzip awscliv2.zip
   sudo ./aws/install

   # Windows
   # Download from: https://awscli.amazonaws.com/AWSCLIV2.msi
   ```

2. **Docker** (for building images)
   ```bash
   # macOS
   brew install --cask docker

   # Linux
   # Follow: https://docs.docker.com/engine/install/
   ```

   **Note for M1/M2 Mac users**: The deployment script automatically builds for linux/amd64 platform (required for App Runner). Cross-compilation may take slightly longer but works seamlessly.

3. **PostgreSQL Client** (for running migrations)
   ```bash
   # macOS
   brew install postgresql@15

   # Ubuntu/Debian
   sudo apt-get install postgresql-client
   ```

### AWS Account Setup

1. **Create AWS Account** (if you don't have one)
   - Go to https://aws.amazon.com/
   - Sign up for free tier

2. **Configure AWS CLI**
   ```bash
   aws configure
   # Enter your:
   # - AWS Access Key ID
   # - AWS Secret Access Key
   # - Default region (e.g., ap-south-1 for Mumbai)
   # - Default output format: json
   ```

3. **Verify Configuration**
   ```bash
   aws sts get-caller-identity
   # Should output your account info
   ```

---

## Quick Start

**Estimated Time**: 30-40 minutes

```bash
# 1. Clone and navigate to project
cd gateway

# 2. Create RDS database (takes ~10 minutes)
./scripts/setup-rds.sh

# 3. Run database migrations
# Use DATABASE_URL from previous step
DATABASE_URL="postgres://..." ./scripts/run-migrations-rds.sh

# 4. Deploy to App Runner
./scripts/deploy-to-apprunner.sh --create

# 5. Configure environment variables in AWS Console
# - Add DATABASE_URL
# - Add OPENAI_API_KEY (if using guardrails)

# 6. Test deployment
curl https://your-service-url.ap-south-1.awsapprunner.com/health
```

---

## Detailed Deployment Steps

### Step 1: Create RDS PostgreSQL Database

Run the setup script:

```bash
./scripts/setup-rds.sh
```

This will:
- ✅ Create a db.t4g.micro PostgreSQL instance (free tier eligible)
- ✅ Configure security groups
- ✅ Enable SSL/TLS encryption
- ✅ Generate a secure password
- ✅ Save credentials to `rds-credentials-flash-gateway-db.txt`

**Output Example**:
```
✅ RDS PostgreSQL setup completed successfully! 🎉

━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
📝 Database Configuration
━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
Instance ID:       flash-gateway-db
Endpoint:          flash-gateway-db.abc123.ap-south-1.rds.amazonaws.com
Port:              5432
Database Name:     gateway
Master Username:   gateway
Master Password:   XyZ...
Region:            ap-south-1

DATABASE_URL:
postgres://gateway:XyZ...@flash-gateway-db.abc123.ap-south-1.rds.amazonaws.com:5432/gateway?sslmode=require
```

**⚠️ Important**: Save the DATABASE_URL - you'll need it for the next steps!

### Step 2: Run Database Migrations

Initialize the database schema:

```bash
# Option 1: Using DATABASE_URL
DATABASE_URL="postgres://..." ./scripts/run-migrations-rds.sh

# Option 2: Using credentials file
DATABASE_URL=$(grep "^postgres://" rds-credentials-*.txt) ./scripts/run-migrations-rds.sh
```

This creates:
- `request_logs` table
- `guardrail_metrics` table
- Performance indexes
- Helpful views for querying

**Expected Output**:
```
✅ All database objects created successfully! 🎉

Tables:  2/2 (expected)
Views:   4/4 (expected)
Indexes: 30 (created)
```

### Step 3: Create ECR Repository & Deploy

The deployment script handles everything:

```bash
# First deployment (creates ECR repo)
./scripts/deploy-to-apprunner.sh
```

This will:
1. ✅ Create ECR repository (if needed)
2. ✅ Build Docker image
3. ✅ Push to ECR
4. ✅ Provide instructions for creating App Runner service

**Note**: The script doesn't create the App Runner service automatically. You'll need to do this via AWS Console (Step 4).

### Step 4: Create App Runner Service (AWS Console)

Since this is a one-time setup, we'll use the AWS Console:

1. **Go to App Runner Console**
   - Navigate to: https://console.aws.amazon.com/apprunner
   - Click "Create service"

2. **Configure Source**
   - **Source**: Container registry
   - **Provider**: Amazon ECR
   - **Container image URI**: `[ACCOUNT-ID].dkr.ecr.[REGION].amazonaws.com/flash-gateway:latest`
   - **Deployment settings**: Automatic
   - Click "Next"

3. **Configure Service**
   - **Service name**: `flash-gateway`
   - **Virtual CPU**: 0.5 vCPU
   - **Memory**: 1 GB (minimum for 0.5 vCPU)
   - **Port**: 8080
   - **Environment variables**:
     - Add `DATABASE_URL`: (paste from Step 1)
     - Add `OPENAI_API_KEY`: (your OpenAI API key, if using guardrails)
   - Click "Next"

4. **Configure Health Check**
   - **Protocol**: HTTP
   - **Path**: `/health`
   - **Interval**: 10 seconds
   - **Timeout**: 5 seconds
   - **Healthy threshold**: 2
   - **Unhealthy threshold**: 3

5. **Auto Scaling**
   - **Min instances**: 1
   - **Max instances**: 2
   - **Concurrency**: 80

6. **Review and Create**
   - Review all settings
   - Click "Create & deploy"

**Deployment Time**: ~5-10 minutes

### Step 5: Verify Deployment

Once deployed, test your endpoints:

```bash
# Get your service URL from AWS Console
SERVICE_URL="your-service.ap-south-1.awsapprunner.com"

# Test health endpoint
curl https://$SERVICE_URL/health

# Test status endpoint
curl https://$SERVICE_URL/status

# Test OpenAI proxy (requires OpenAI API key in Authorization header)
curl -X POST https://$SERVICE_URL/v1/chat/completions \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer sk-..." \
  -d '{
    "model": "gpt-3.5-turbo",
    "messages": [{"role": "user", "content": "Hello!"}]
  }'
```

---

## Environment Variables

### Required

| Variable | Description | Example |
|----------|-------------|---------|
| `DATABASE_URL` | PostgreSQL connection string | `postgres://user:pass@host:5432/db?sslmode=require` |

### Optional

| Variable | Description | Default |
|----------|-------------|---------|
| `OPENAI_API_KEY` | OpenAI API key for moderation guardrails | - |
| `PORT` | Server port (auto-set by App Runner) | `8080` |
| `CONFIG_FILE` | Config file path | `configs/providers.production.yaml` |

### Setting Environment Variables

**Via AWS Console**:
1. Go to App Runner service
2. Click "Configuration" tab
3. Click "Edit" under "Environment variables"
4. Add variables
5. Click "Save"

**Via AWS CLI**:
```bash
aws apprunner update-service \
  --service-arn "arn:aws:apprunner:..." \
  --source-configuration '{
    "ImageRepository": {
      "ImageConfiguration": {
        "RuntimeEnvironmentVariables": {
          "DATABASE_URL": "postgres://...",
          "OPENAI_API_KEY": "sk-..."
        }
      }
    }
  }'
```

---

## Troubleshooting

### Issue: App Runner service fails to start

**Symptoms**: Service shows "Failed" status

**Solutions**:
1. Check CloudWatch Logs in App Runner console
2. Verify DATABASE_URL format: `postgres://user:pass@host:5432/db?sslmode=require`
3. Ensure RDS security group allows inbound on port 5432
4. Check if RDS instance is running

### Issue: Cannot connect to database

**Symptoms**: "connection refused" errors in logs

**Solutions**:
1. Verify RDS is publicly accessible (required for App Runner)
2. Check security group inbound rules
3. Test connection locally:
   ```bash
   psql "postgres://..." -c "SELECT 1;"
   ```
4. Ensure `sslmode=require` is in connection string

### Issue: Health check failing

**Symptoms**: App Runner keeps restarting service

**Solutions**:
1. Check if port 8080 is exposed in Dockerfile
2. Verify `/health` endpoint works:
   ```bash
   docker run -p 8080:8080 flash-gateway:latest
   curl localhost:8080/health
   ```
3. Check CloudWatch logs for startup errors

### Issue: High costs

**Symptoms**: Unexpected AWS charges

**Solutions**:
1. Check if free tier limits exceeded
2. Reduce auto-scaling max instances to 1
3. Use smaller RDS instance (db.t4g.micro is cheapest)
4. Enable App Runner request-based billing
5. Delete unused ECR images

### Issue: Slow response times

**Symptoms**: High latency on requests

**Solutions**:
1. Check CloudWatch metrics for CPU/memory usage
2. Scale up App Runner instance (0.5 vCPU, 1 GB)
3. Optimize database queries
4. Add database connection pooling
5. Enable RDS Performance Insights

---

## Monitoring & Maintenance

### CloudWatch Logs

View application logs:
```bash
aws logs tail /aws/apprunner/flash-gateway/service --follow
```

### CloudWatch Metrics

Key metrics to monitor:
- **App Runner**:
  - `ActiveInstances` - Number of running instances
  - `RequestCount` - Total requests
  - `Status2xx/4xx/5xx` - Response status counts
  - `ResponseTime` - Latency

- **RDS**:
  - `CPUUtilization` - Database CPU usage
  - `DatabaseConnections` - Active connections
  - `FreeStorageSpace` - Available disk space

### Database Queries

Check recent requests:
```sql
-- Connect to RDS
psql "postgres://..."

-- Recent requests
SELECT * FROM recent_request_logs LIMIT 10;

-- Guardrail failures
SELECT * FROM recent_guardrail_failures LIMIT 10;

-- Performance summary
SELECT * FROM guardrail_performance_summary;
```

### Backup & Recovery

RDS automatically backs up daily (7-day retention).

**Manual Backup**:
```bash
aws rds create-db-snapshot \
  --db-instance-identifier flash-gateway-db \
  --db-snapshot-identifier flash-gateway-backup-$(date +%Y%m%d)
```

**Restore from Backup**:
```bash
aws rds restore-db-instance-from-db-snapshot \
  --db-instance-identifier flash-gateway-db-restored \
  --db-snapshot-identifier flash-gateway-backup-20240101
```

---

## Scaling

### Horizontal Scaling (More Instances)

Increase max instances in App Runner:
```bash
aws apprunner update-service \
  --service-arn "arn:aws:apprunner:..." \
  --auto-scaling-configuration-arn "arn:aws:apprunner:...:autoscalingconfiguration/..."
```

### Vertical Scaling (Bigger Instances)

**App Runner**:
- Increase vCPU/Memory via Console or CLI
- Options: 0.25-4 vCPU, 0.5-12 GB

**RDS**:
```bash
# Upgrade to db.t4g.small
aws rds modify-db-instance \
  --db-instance-identifier flash-gateway-db \
  --db-instance-class db.t4g.small \
  --apply-immediately
```

### Database Optimization

1. **Connection Pooling**: Already configured (max 25 connections)
2. **Indexes**: Automatically created by migrations
3. **Vacuum**: Runs automatically on RDS
4. **Query Optimization**: Use `EXPLAIN ANALYZE` for slow queries

---

## Production Checklist

Before going live:

- [ ] RDS database created and migrations run
- [ ] App Runner service deployed and healthy
- [ ] Environment variables set (DATABASE_URL, OPENAI_API_KEY)
- [ ] Health checks passing
- [ ] Test all API endpoints
- [ ] CloudWatch alarms configured
- [ ] Backup retention verified (7 days)
- [ ] Security group rules reviewed
- [ ] SSL/TLS enabled (automatic with App Runner)
- [ ] Cost alerts configured
- [ ] Documentation updated with service URLs
- [ ] Team has access to AWS Console

---

## Additional Resources

- [AWS App Runner Documentation](https://docs.aws.amazon.com/apprunner/)
- [Amazon RDS PostgreSQL](https://docs.aws.amazon.com/AmazonRDS/latest/UserGuide/CHAP_PostgreSQL.html)
- [AWS Free Tier](https://aws.amazon.com/free/)
- [Flash Gateway CLAUDE.md](../CLAUDE.md) - Development guide

---

## Support

For issues or questions:
1. Check [Troubleshooting](#troubleshooting) section
2. Review CloudWatch logs
3. Consult AWS documentation
4. Open an issue on GitHub

---

**Last Updated**: 2025-10-26
