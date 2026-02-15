#!/usr/bin/env bash
# ==============================================================================
# k8s-log-collector.sh
# SRE Automation: Collects logs from all pods in a namespace, detects errors,
#                 and outputs a triage summary
# Usage: ./k8s-log-collector.sh [namespace] [--lines 200] [--save]
# Example: ./k8s-log-collector.sh production --lines 500 --save
# ==============================================================================

set -euo pipefail

# ── Args ──────────────────────────────────────────────────────────────────────
NAMESPACE="${1:-production}"
LINES=200
SAVE_LOGS=false

shift || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --lines) LINES="$2"; shift 2 ;;
    --save)  SAVE_LOGS=true;  shift ;;
    *) echo "Unknown option: $1"; exit 1 ;;
  esac
done

TIMESTAMP=$(date '+%Y%m%d-%H%M%S')
OUTPUT_DIR="/tmp/k8s-logs-${NAMESPACE}-${TIMESTAMP}"
[[ "$SAVE_LOGS" == true ]] && mkdir -p "$OUTPUT_DIR"

# ── Colours ───────────────────────────────────────────────────────────────────
RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
BLUE='\033[0;34m'; NC='\033[0m'; BOLD='\033[1m'

log()     { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success() { echo -e "${GREEN}✓${NC} $*"; }
warn()    { echo -e "${YELLOW}⚠${NC}  $*"; }
error()   { echo -e "${RED}✗${NC}  $*"; }

echo -e "\n${BOLD}── Kubernetes Log Collector & Triage ───────────────────────${NC}"
log "Namespace : ${NAMESPACE}"
log "Lines     : last ${LINES} per pod"
log "Save logs : ${SAVE_LOGS}"

# ── Verify kubectl context ─────────────────────────────────────────────────────
CONTEXT=$(kubectl config current-context 2>/dev/null)
CLUSTER=$(kubectl config view --minify -o jsonpath='{.clusters[0].name}' 2>/dev/null)
log "Context   : ${CONTEXT}"
log "Cluster   : ${CLUSTER}"

# ── Get all pods in namespace ─────────────────────────────────────────────────
echo -e "\n${BOLD}── Pod Status ───────────────────────────────────────────────${NC}"
POD_LIST=$(kubectl get pods -n "$NAMESPACE" \
  --no-headers \
  -o custom-columns='NAME:.metadata.name,STATUS:.status.phase,READY:.status.containerStatuses[0].ready,RESTARTS:.status.containerStatuses[0].restartCount' \
  2>/dev/null)

if [[ -z "$POD_LIST" ]]; then
  warn "No pods found in namespace: ${NAMESPACE}"
  exit 0
fi

echo "$POD_LIST"

# ── Track issues ──────────────────────────────────────────────────────────────
declare -A ERROR_COUNT
TOTAL_ERRORS=0
TOTAL_WARNINGS=0

# ── Collect and analyse logs ──────────────────────────────────────────────────
echo -e "\n${BOLD}── Log Analysis ─────────────────────────────────────────────${NC}"
PODS=$(kubectl get pods -n "$NAMESPACE" --no-headers -o custom-columns='NAME:.metadata.name' 2>/dev/null)

while IFS= read -r pod; do
  [[ -z "$pod" ]] && continue
  log "Analysing: ${pod}"

  LOGS=$(kubectl logs "$pod" -n "$NAMESPACE" --tail="$LINES" 2>/dev/null || echo "")

  # Save logs if requested
  if [[ "$SAVE_LOGS" == true && -n "$LOGS" ]]; then
    echo "$LOGS" > "${OUTPUT_DIR}/${pod}.log"
  fi

  # Count errors and warnings
  pod_errors=$(echo "$LOGS"   | grep -ciE '\b(ERROR|FATAL|CRITICAL|Exception|panic)\b' || true)
  pod_warns=$(echo  "$LOGS"   | grep -ciE '\b(WARN|WARNING)\b'                         || true)
  oom_killed=$(kubectl get pod "$pod" -n "$NAMESPACE" \
    -o jsonpath='{.status.containerStatuses[0].lastState.terminated.reason}' 2>/dev/null || echo "")

  ERROR_COUNT["$pod"]=$pod_errors
  TOTAL_ERRORS=$(( TOTAL_ERRORS + pod_errors ))
  TOTAL_WARNINGS=$(( TOTAL_WARNINGS + pod_warns ))

  if [[ "$oom_killed" == "OOMKilled" ]]; then
    error "  ${pod} — OOMKilled! Pod was killed due to memory limit"
  elif [[ $pod_errors -gt 10 ]]; then
    error   "  ${pod} — ${pod_errors} errors, ${pod_warns} warnings in last ${LINES} lines"
  elif [[ $pod_errors -gt 0 ]]; then
    warn    "  ${pod} — ${pod_errors} errors, ${pod_warns} warnings in last ${LINES} lines"
  else
    success "  ${pod} — clean (0 errors, ${pod_warns} warnings)"
  fi

done <<< "$PODS"

# ── Summary ───────────────────────────────────────────────────────────────────
echo -e "\n${BOLD}── Triage Summary ───────────────────────────────────────────${NC}"
echo "  Namespace   : ${NAMESPACE}"
echo "  Total errors: ${TOTAL_ERRORS}"
echo "  Total warns : ${TOTAL_WARNINGS}"
[[ "$SAVE_LOGS" == true ]] && echo "  Logs saved  : ${OUTPUT_DIR}/"

if [[ $TOTAL_ERRORS -eq 0 ]]; then
  echo -e "\n${GREEN}${BOLD}  All pods clean — no errors detected ✓${NC}\n"
else
  echo -e "\n${RED}${BOLD}  Action required — ${TOTAL_ERRORS} errors across pods ✗${NC}\n"
fi
