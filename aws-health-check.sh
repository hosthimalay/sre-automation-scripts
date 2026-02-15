#!/usr/bin/env bash
# ==============================================================================
# aws-health-check.sh
# SRE Automation: Checks health of key AWS resources and outputs a summary
# Usage: ./aws-health-check.sh [--region eu-west-1] [--env prod]
# ==============================================================================

set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────────────────
REGION="${AWS_DEFAULT_REGION:-eu-west-1}"
ENV_TAG="${1:-prod}"
TIMESTAMP=$(date '+%Y-%m-%d %H:%M:%S')
REPORT_FILE="/tmp/aws-health-report-$(date +%Y%m%d-%H%M%S).txt"
EXIT_CODE=0

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; NC='\033[0m'; BOLD='\033[1m'

log()     { echo -e "${BLUE}[INFO]${NC}  $*"; }
success() { echo -e "${GREEN}[OK]${NC}    $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; EXIT_CODE=1; }
error()   { echo -e "${RED}[FAIL]${NC}  $*"; EXIT_CODE=1; }

# ── Header ────────────────────────────────────────────────────────────────────
echo -e "\n${BOLD}=========================================${NC}"
echo -e "${BOLD}  AWS Infrastructure Health Check${NC}"
echo -e "${BOLD}  Region: ${REGION} | Env: ${ENV_TAG}${NC}"
echo -e "${BOLD}  Time:   ${TIMESTAMP}${NC}"
echo -e "${BOLD}=========================================${NC}\n"

# ── Check AWS CLI ─────────────────────────────────────────────────────────────
if ! command -v aws &>/dev/null; then
  error "AWS CLI not found. Install it first."
  exit 1
fi

if ! aws sts get-caller-identity --region "$REGION" &>/dev/null; then
  error "AWS credentials not configured or expired."
  exit 1
fi

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
log "Authenticated as account: ${ACCOUNT_ID}"

# ── EC2 Instance Status ───────────────────────────────────────────────────────
echo -e "\n${BOLD}── EC2 Instances ─────────────────────────────────────────${NC}"
INSTANCES=$(aws ec2 describe-instances \
  --region "$REGION" \
  --filters "Name=tag:Environment,Values=${ENV_TAG}" "Name=instance-state-name,Values=running,stopped,stopping" \
  --query 'Reservations[].Instances[].[InstanceId,State.Name,InstanceType,Tags[?Key==`Name`].Value|[0]]' \
  --output text 2>/dev/null)

if [[ -z "$INSTANCES" ]]; then
  warn "No EC2 instances found for environment: ${ENV_TAG}"
else
  while IFS=$'\t' read -r id state type name; do
    if [[ "$state" == "running" ]]; then
      success "EC2 ${id} (${name:-unnamed}) — ${state} [${type}]"
    elif [[ "$state" == "stopped" ]]; then
      warn    "EC2 ${id} (${name:-unnamed}) — ${state} [${type}]"
    else
      error   "EC2 ${id} (${name:-unnamed}) — ${state} [${type}]"
    fi
  done <<< "$INSTANCES"
fi

# ── RDS Instance Status ───────────────────────────────────────────────────────
echo -e "\n${BOLD}── RDS Instances ─────────────────────────────────────────${NC}"
RDS_INSTANCES=$(aws rds describe-db-instances \
  --region "$REGION" \
  --query 'DBInstances[].[DBInstanceIdentifier,DBInstanceStatus,DBInstanceClass,Engine]' \
  --output text 2>/dev/null)

if [[ -z "$RDS_INSTANCES" ]]; then
  warn "No RDS instances found in region: ${REGION}"
else
  while IFS=$'\t' read -r id status class engine; do
    if [[ "$status" == "available" ]]; then
      success "RDS ${id} — ${status} [${engine} | ${class}]"
    else
      warn    "RDS ${id} — ${status} [${engine} | ${class}]"
    fi
  done <<< "$RDS_INSTANCES"
fi

# ── ALB Target Group Health ───────────────────────────────────────────────────
echo -e "\n${BOLD}── Load Balancer Target Groups ───────────────────────────${NC}"
TG_ARNS=$(aws elbv2 describe-target-groups \
  --region "$REGION" \
  --query 'TargetGroups[].TargetGroupArn' \
  --output text 2>/dev/null)

if [[ -z "$TG_ARNS" ]]; then
  warn "No ALB target groups found"
else
  for tg_arn in $TG_ARNS; do
    tg_name=$(echo "$tg_arn" | awk -F':targetgroup/' '{print $2}' | cut -d/ -f1)
    HEALTH=$(aws elbv2 describe-target-health \
      --target-group-arn "$tg_arn" \
      --region "$REGION" \
      --query 'TargetHealthDescriptions[].[Target.Id,TargetHealth.State]' \
      --output text 2>/dev/null)

    unhealthy=0
    healthy=0
    while IFS=$'\t' read -r target_id target_state; do
      [[ "$target_state" == "healthy"   ]] && ((healthy++))   || true
      [[ "$target_state" != "healthy"   ]] && ((unhealthy++)) || true
    done <<< "$HEALTH"

    if [[ $unhealthy -gt 0 ]]; then
      error "TG ${tg_name} — ${healthy} healthy, ${unhealthy} unhealthy targets"
    else
      success "TG ${tg_name} — ${healthy} healthy targets"
    fi
  done
fi

# ── CloudWatch Alarms in ALARM State ─────────────────────────────────────────
echo -e "\n${BOLD}── CloudWatch Alarms in ALARM State ─────────────────────${NC}"
ALARMS=$(aws cloudwatch describe-alarms \
  --region "$REGION" \
  --state-value ALARM \
  --query 'MetricAlarms[].[AlarmName,StateReason]' \
  --output text 2>/dev/null)

if [[ -z "$ALARMS" ]]; then
  success "No CloudWatch alarms currently in ALARM state"
else
  while IFS=$'\t' read -r alarm_name reason; do
    error "ALARM: ${alarm_name} — ${reason}"
  done <<< "$ALARMS"
fi

# ── Summary ───────────────────────────────────────────────────────────────────
echo -e "\n${BOLD}=========================================${NC}"
if [[ $EXIT_CODE -eq 0 ]]; then
  echo -e "${GREEN}${BOLD}  RESULT: ALL CHECKS PASSED ✓${NC}"
else
  echo -e "${RED}${BOLD}  RESULT: ISSUES DETECTED — Review above ✗${NC}"
fi
echo -e "${BOLD}=========================================\n${NC}"

exit $EXIT_CODE
