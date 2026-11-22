#!/usr/bin/env bash
# Minimal failure notification. The message contains no patient or backup payload data.
set -euo pipefail
unit="${1:-unknown-unit}"
host="$(hostname -f 2>/dev/null || hostname)"
when="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
message="Dental backup unit failed: $unit on $host at $when"

logger -t dental-backup -p user.err -- "$message" || true

if [[ -n "${DENTAL_BACKUP_ALERT_NTFY_URL:-}" ]]; then
  [[ "$DENTAL_BACKUP_ALERT_NTFY_URL" == https://* ]] || {
    printf '%s\n' 'Alert endpoint must use HTTPS.' >&2
    exit 2
  }
  [[ "$DENTAL_BACKUP_ALERT_NTFY_URL" != * || {
    printf '%s\n' 'Alert endpoint contains invalid characters.' >&2
    exit 2
  }
  command -v curl >/dev/null || { printf '%s\n' 'curl is required for HTTPS alerts.' >&2; exit 3; }
  curl --fail --silent --show-error --max-time 10 \
    --config <(printf 'url = "%s"\n' "$DENTAL_BACKUP_ALERT_NTFY_URL") \
    --request POST --data-binary "$message" >/dev/null
fi
\n'* && "$DENTAL_BACKUP_ALERT_NTFY_URL" != *'"'* && "$DENTAL_BACKUP_ALERT_NTFY_URL" != *'\\\\'* ]] || {
    printf '%s\n' 'Alert endpoint contains invalid characters.' >&2
    exit 2
  }
  command -v curl >/dev/null || { printf '%s\n' 'curl is required for HTTPS alerts.' >&2; exit 3; }
  curl --fail --silent --show-error --max-time 10 \
    --config <(printf 'url = "%s"\n' "$DENTAL_BACKUP_ALERT_NTFY_URL") \
    --request POST --data-binary "$message" >/dev/null
fi
