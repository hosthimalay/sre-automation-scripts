# Bash Automation Scripts — SRE & AWS Operations

A collection of production-grade Bash scripts demonstrating SRE automation, AWS operations, and DevOps workflows.

## Scripts

| Script | Purpose |
|--------|---------|
| `aws-health-check.sh` | Checks EC2, RDS, ALB and CloudWatch alarm health across an environment |
| `ecr-build-push-deploy.sh` | Automates Docker build → ECR push → Kubernetes rolling deployment |
| `s3-backup-with-retention.sh` | Compressed backup to S3 with configurable retention policy |
| `k8s-log-collector.sh` | Collects pod logs, detects errors/warnings, outputs triage summary |
| `tf-safe-deploy.sh` | Safe Terraform plan → review → apply with destructive change detection |

## Usage

```bash
# Make scripts executable
chmod +x *.sh

# AWS environment health check
./aws-health-check.sh prod

# Build, push, and deploy a new image
./ecr-build-push-deploy.sh v1.2.3
./ecr-build-push-deploy.sh v1.2.3 --dry-run   # Preview only

# Backup /var/app/data to S3, keep 30 days
./s3-backup-with-retention.sh /var/app/data my-backup-bucket 30

# Collect and triage pod logs
./k8s-log-collector.sh production --lines 500 --save

# Safe Terraform deploy with environment guard
./tf-safe-deploy.sh --env dev
./tf-safe-deploy.sh --env prod                  # Prompts for confirmation
./tf-safe-deploy.sh --env prod --force          # Skip destructive change block
```

## What These Demonstrate

- `set -euo pipefail` — fail-fast error handling
- Argument parsing with validation
- Coloured output and structured logging
- AWS CLI automation (EC2, RDS, ALB, S3, CloudWatch)
- Kubernetes automation (kubectl, log analysis)
- Docker + ECR workflows
- Terraform plan safety checks
- Trap-based cleanup handlers
- Dry-run modes for safe testing
