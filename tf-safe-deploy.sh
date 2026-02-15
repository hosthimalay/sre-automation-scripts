#!/usr/bin/env bash
# ==============================================================================
# tf-safe-deploy.sh
# SRE Automation: Safe Terraform plan → review → apply workflow
# Blocks apply if destructive changes (destroy) are detected unless --force
# Usage: ./tf-safe-deploy.sh [--env dev|staging|prod] [--force] [--destroy]
# ==============================================================================

set -euo pipefail

# ── Args ──────────────────────────────────────────────────────────────────────
ENV="dev"
FORCE=false
DESTROY=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --env)     ENV="$2"; shift 2 ;;
    --force)   FORCE=true;   shift ;;
    --destroy) DESTROY=true; shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

PLAN_FILE="tfplan-${ENV}-$(date +%Y%m%d-%H%M%S)"
VAR_FILE="terraform.tfvars"

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; NC='\033[0m'; BOLD='\033[1m'

log()     { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success() { echo -e "${GREEN}✓${NC} $*"; }
warn()    { echo -e "${YELLOW}⚠${NC}  $*"; }
error()   { echo -e "${RED}✗ ERROR:${NC} $*" >&2; exit 1; }

echo -e "\n${BOLD}══════════════════════════════════════════${NC}"
echo -e "${BOLD}  Terraform Safe Deploy — ENV: ${ENV}${NC}"
echo -e "${BOLD}══════════════════════════════════════════${NC}\n"

# ── Preflight ────────────────────────────────────────────────────────────────
command -v terraform &>/dev/null || error "terraform not found"
[[ -f "$VAR_FILE" ]] || error "terraform.tfvars not found. Copy terraform.tfvars.example"

TF_VERSION=$(terraform version -json | python3 -c "import sys,json; print(json.load(sys.stdin)['terraform_version'])" 2>/dev/null || terraform version | head -1)
log "Terraform version : ${TF_VERSION}"
log "Environment       : ${ENV}"
log "Var file          : ${VAR_FILE}"

# ── Production guard ──────────────────────────────────────────────────────────
if [[ "$ENV" == "prod" && "$FORCE" == false ]]; then
  warn "You are targeting PRODUCTION."
  read -rp "  Type 'yes-i-am-sure' to continue: " CONFIRM
  [[ "$CONFIRM" == "yes-i-am-sure" ]] || { log "Aborted."; exit 0; }
fi

# ── Init ──────────────────────────────────────────────────────────────────────
log "Running terraform init..."
terraform init -input=false -upgrade 2>&1 | tail -5
success "Init complete"

# ── Validate ─────────────────────────────────────────────────────────────────
log "Running terraform validate..."
terraform validate
success "Validate passed"

# ── Plan ──────────────────────────────────────────────────────────────────────
log "Running terraform plan..."
PLAN_ARGS="-var-file=${VAR_FILE} -var=environment=${ENV} -out=${PLAN_FILE} -input=false"
[[ "$DESTROY" == true ]] && PLAN_ARGS="${PLAN_ARGS} -destroy"

terraform plan $PLAN_ARGS

# ── Analyse plan for destructive changes ─────────────────────────────────────
PLAN_SUMMARY=$(terraform show -json "$PLAN_FILE" 2>/dev/null | \
  python3 -c "
import sys, json
plan = json.load(sys.stdin)
changes = plan.get('resource_changes', [])
adds     = sum(1 for c in changes if 'create'  in c.get('change', {}).get('actions', []))
destroys = sum(1 for c in changes if 'delete'  in c.get('change', {}).get('actions', []))
updates  = sum(1 for c in changes if 'update'  in c.get('change', {}).get('actions', []))
replaces = sum(1 for c in changes if 'replace' in c.get('change', {}).get('actions', []))
print(f'{adds},{destroys},{updates},{replaces}')
" 2>/dev/null || echo "0,0,0,0")

IFS=',' read -r ADDS DESTROYS UPDATES REPLACES <<< "$PLAN_SUMMARY"
echo ""
log "Plan summary: +${ADDS} add | ~${UPDATES} update | -${DESTROYS} destroy | ±${REPLACES} replace"

if [[ $DESTROYS -gt 0 || $REPLACES -gt 0 ]]; then
  if [[ "$FORCE" == false ]]; then
    error "DESTRUCTIVE CHANGES DETECTED (${DESTROYS} destroy, ${REPLACES} replace). Use --force to proceed."
  else
    warn "Proceeding with destructive changes (--force enabled)"
  fi
fi

# ── Confirm apply ─────────────────────────────────────────────────────────────
echo ""
read -rp "Apply this plan? (yes/no): " APPLY_CONFIRM
[[ "$APPLY_CONFIRM" == "yes" ]] || { log "Apply cancelled."; rm -f "$PLAN_FILE"; exit 0; }

# ── Apply ─────────────────────────────────────────────────────────────────────
log "Applying..."
terraform apply -input=false "$PLAN_FILE"

# ── Cleanup ───────────────────────────────────────────────────────────────────
rm -f "$PLAN_FILE"

echo -e "\n${GREEN}${BOLD}  Terraform apply complete ✓${NC}\n"
