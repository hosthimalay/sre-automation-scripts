#!/usr/bin/env bash
# ==============================================================================
# ecr-build-push-deploy.sh
# Automates: Docker build → ECR push → Kubernetes rolling deployment
# Usage: ./ecr-build-push-deploy.sh <image-tag> [--dry-run]
# Example: ./ecr-build-push-deploy.sh v1.2.3
# ==============================================================================

set -euo pipefail

# ── Config ────────────────────────────────────────────────────────────────────
AWS_REGION="${AWS_DEFAULT_REGION:-eu-west-1}"
ECR_REPO_NAME="node-app"
K8S_NAMESPACE="production"
K8S_DEPLOYMENT="node-app"
APP_DIR="$(dirname "$0")/../project2-k8s-app/app"
DRY_RUN=false

# ── Parse Args ────────────────────────────────────────────────────────────────
IMAGE_TAG="${1:-latest}"
[[ "${2:-}" == "--dry-run" ]] && DRY_RUN=true

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; NC='\033[0m'; BOLD='\033[1m'

log()     { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success() { echo -e "${GREEN}✓${NC} $*"; }
error()   { echo -e "${RED}✗ ERROR:${NC} $*" >&2; exit 1; }
step()    { echo -e "\n${BOLD}── Step $* ──────────────────────────────────${NC}"; }

[[ "$DRY_RUN" == true ]] && log "${YELLOW}DRY RUN mode — no actual changes will be made${NC}"

# ── Preflight checks ──────────────────────────────────────────────────────────
step "1/5: Preflight Checks"
command -v docker  &>/dev/null || error "docker not found"
command -v aws     &>/dev/null || error "aws CLI not found"
command -v kubectl &>/dev/null || error "kubectl not found"

ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ECR_URI="${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"
log "Account ID : ${ACCOUNT_ID}"
log "ECR URI    : ${ECR_URI}"
log "Image tag  : ${IMAGE_TAG}"
log "Namespace  : ${K8S_NAMESPACE}"
success "Preflight passed"

# ── ECR Login ─────────────────────────────────────────────────────────────────
step "2/5: ECR Login"
if [[ "$DRY_RUN" == false ]]; then
  aws ecr get-login-password --region "$AWS_REGION" | \
    docker login --username AWS --password-stdin "${ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com"
  success "Logged in to ECR"
else
  log "[DRY RUN] Would login to ECR"
fi

# ── Docker Build ──────────────────────────────────────────────────────────────
step "3/5: Docker Build"
log "Building image from: ${APP_DIR}"
FULL_IMAGE="${ECR_URI}:${IMAGE_TAG}"
LATEST_IMAGE="${ECR_URI}:latest"

if [[ "$DRY_RUN" == false ]]; then
  docker build \
    --tag "$FULL_IMAGE" \
    --tag "$LATEST_IMAGE" \
    --label "git-commit=$(git rev-parse --short HEAD 2>/dev/null || echo 'unknown')" \
    --label "build-date=$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    "$APP_DIR"
  success "Image built: ${FULL_IMAGE}"
else
  log "[DRY RUN] Would build: docker build -t ${FULL_IMAGE} ${APP_DIR}"
fi

# ── ECR Push ──────────────────────────────────────────────────────────────────
step "4/5: Push to ECR"
if [[ "$DRY_RUN" == false ]]; then
  docker push "$FULL_IMAGE"
  docker push "$LATEST_IMAGE"
  success "Pushed to ECR: ${FULL_IMAGE}"
  success "Pushed to ECR: ${LATEST_IMAGE}"
else
  log "[DRY RUN] Would push: ${FULL_IMAGE}"
fi

# ── Kubernetes Rolling Deploy ─────────────────────────────────────────────────
step "5/5: Kubernetes Rolling Deploy"
if [[ "$DRY_RUN" == false ]]; then
  log "Updating deployment image..."
  kubectl set image "deployment/${K8S_DEPLOYMENT}" \
    "${K8S_DEPLOYMENT}=${FULL_IMAGE}" \
    --namespace "$K8S_NAMESPACE"

  log "Waiting for rollout to complete..."
  kubectl rollout status "deployment/${K8S_DEPLOYMENT}" \
    --namespace "$K8S_NAMESPACE" \
    --timeout=180s

  log "Current pod status:"
  kubectl get pods --namespace "$K8S_NAMESPACE" -l "app=${K8S_DEPLOYMENT}"
  success "Deployment complete!"
else
  log "[DRY RUN] Would run: kubectl set image deployment/${K8S_DEPLOYMENT} ..."
fi

# ── Done ──────────────────────────────────────────────────────────────────────
echo -e "\n${GREEN}${BOLD}════════════════════════════════════════${NC}"
echo -e "${GREEN}${BOLD}  Deploy complete: ${FULL_IMAGE}${NC}"
echo -e "${GREEN}${BOLD}════════════════════════════════════════${NC}\n"
