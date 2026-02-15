#!/usr/bin/env bash
# ==============================================================================
# s3-backup-with-retention.sh
# SRE Automation: Compresses a directory, uploads to S3, enforces retention
# Usage: ./s3-backup-with-retention.sh <source-dir> <s3-bucket> [days-to-keep]
# Example: ./s3-backup-with-retention.sh /var/app/data my-backup-bucket 30
# ==============================================================================

set -euo pipefail

# ── Arguments ─────────────────────────────────────────────────────────────────
SOURCE_DIR="${1:?Usage: $0 <source-dir> <s3-bucket> [days-to-keep]}"
S3_BUCKET="${2:?Usage: $0 <source-dir> <s3-bucket> [days-to-keep]}"
RETENTION_DAYS="${3:-30}"
AWS_REGION="${AWS_DEFAULT_REGION:-eu-west-1}"
S3_PREFIX="backups"
TIMESTAMP=$(date '+%Y%m%d-%H%M%S')
BACKUP_NAME="backup-${TIMESTAMP}.tar.gz"
TMP_DIR=$(mktemp -d)
BACKUP_PATH="${TMP_DIR}/${BACKUP_NAME}"
CHECKSUM_FILE="${TMP_DIR}/${BACKUP_NAME}.sha256"

# ── Colours ───────────────────────────────────────────────────────────────────
GREEN='\033[0;32m'; RED='\033[0;31m'; BLUE='\033[0;34m'; NC='\033[0m'; BOLD='\033[1m'
log()     { echo -e "${BLUE}[$(date +%H:%M:%S)]${NC} $*"; }
success() { echo -e "${GREEN}✓${NC} $*"; }
error()   { echo -e "${RED}✗ ERROR:${NC} $*" >&2; exit 1; }

# ── Cleanup on exit ───────────────────────────────────────────────────────────
trap 'rm -rf "$TMP_DIR"; log "Cleaned up temporary files"' EXIT

echo -e "\n${BOLD}── S3 Backup with Retention ────────────────────────────────${NC}"
log "Source      : ${SOURCE_DIR}"
log "Bucket      : s3://${S3_BUCKET}/${S3_PREFIX}/"
log "Retention   : ${RETENTION_DAYS} days"
log "Backup name : ${BACKUP_NAME}"

# ── Validate source dir ───────────────────────────────────────────────────────
[[ -d "$SOURCE_DIR" ]] || error "Source directory not found: ${SOURCE_DIR}"

# ── Compress ──────────────────────────────────────────────────────────────────
log "Compressing ${SOURCE_DIR}..."
tar -czf "$BACKUP_PATH" -C "$(dirname "$SOURCE_DIR")" "$(basename "$SOURCE_DIR")"
BACKUP_SIZE=$(du -sh "$BACKUP_PATH" | cut -f1)
success "Compressed: ${BACKUP_NAME} (${BACKUP_SIZE})"

# ── Generate checksum ─────────────────────────────────────────────────────────
sha256sum "$BACKUP_PATH" > "$CHECKSUM_FILE"
success "SHA256 checksum generated"

# ── Upload to S3 ──────────────────────────────────────────────────────────────
log "Uploading to S3..."
aws s3 cp "$BACKUP_PATH" "s3://${S3_BUCKET}/${S3_PREFIX}/${BACKUP_NAME}" \
  --region "$AWS_REGION" \
  --metadata "source-dir=${SOURCE_DIR},timestamp=${TIMESTAMP},size=${BACKUP_SIZE}"

aws s3 cp "$CHECKSUM_FILE" "s3://${S3_BUCKET}/${S3_PREFIX}/${BACKUP_NAME}.sha256" \
  --region "$AWS_REGION"

success "Upload complete: s3://${S3_BUCKET}/${S3_PREFIX}/${BACKUP_NAME}"

# ── Enforce retention — delete old backups ────────────────────────────────────
log "Enforcing ${RETENTION_DAYS}-day retention policy..."
CUTOFF_DATE=$(date -d "-${RETENTION_DAYS} days" '+%Y-%m-%d' 2>/dev/null || \
              date -v "-${RETENTION_DAYS}d" '+%Y-%m-%d')  # macOS fallback

DELETED=0
while IFS= read -r old_key; do
  if [[ -n "$old_key" ]]; then
    aws s3 rm "s3://${S3_BUCKET}/${old_key}" --region "$AWS_REGION"
    log "Deleted old backup: ${old_key}"
    ((DELETED++))
  fi
done < <(aws s3api list-objects-v2 \
  --bucket "$S3_BUCKET" \
  --prefix "${S3_PREFIX}/" \
  --region "$AWS_REGION" \
  --query "Contents[?LastModified<='${CUTOFF_DATE}'].Key" \
  --output text 2>/dev/null | tr '\t' '\n' | grep -v '^$' || true)

success "Retention cleanup: ${DELETED} old backup(s) removed"

# ── List current backups ──────────────────────────────────────────────────────
log "Current backups in s3://${S3_BUCKET}/${S3_PREFIX}/:"
aws s3 ls "s3://${S3_BUCKET}/${S3_PREFIX}/" --region "$AWS_REGION" \
  --human-readable --summarize 2>/dev/null || true

echo -e "\n${GREEN}${BOLD}Backup completed successfully: ${BACKUP_NAME}${NC}\n"
