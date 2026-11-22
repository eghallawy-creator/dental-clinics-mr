#!/usr/bin/env bash
# Minimal failure notification. The message contains no patient or backup payload data.
set -euo pipefail
unit="${1:-unknown-unit}"
host="$(hostname -f 2>/dev/null || hostname)"
when="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
message="Dental backup unit failed: $unit on $host at $when"

logger -t dental-backup -p user.err -- "$message" || true

if [[ -n "${DENTAL_BACKUP_ALERT_NTFY_URL:-}" ]]; then
  if [[ "$DENTAL_BACKUP_ALERT_NTFY_URL" != https://* ]]; then
    printf '%s\n' 'Alert endpoint must use HTTPS.' >&2
    exit 2
  fi
  if [[ "$DENTAL_BACKUP_ALERT_NTFY_URL" == *$'\n'* || "$DENTAL_BACKUP_ALERT_NTFY_URL" == *'"'* || "$DENTAL_BACKUP_ALERT_NTFY_URL" == *\\* ]]; then
    printf '%s\n' 'Alert endpoint contains invalid characters.' >&2
    exit 2
  fi
  command -v curl >/dev/null || { printf '%s\n' 'curl is required for HTTPS alerts.' >&2; exit 3; }
  python3 - "$DENTAL_BACKUP_ALERT_NTFY_URL" <<'PY'
import sys
from urllib.parse import urlsplit
url = sys.argv[1]
if any(ord(ch) < 32 or ord(ch) == 127 for ch in url):
    raise SystemExit("Alert URL contains control characters.")
parsed = urlsplit(url)
if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.fragment:
    raise SystemExit("Alert endpoint must be HTTPS without embedded credentials or fragment.")
PY
  curl --fail --silent --show-error --connect-timeout 5 --max-time 10 \
    --request POST --header 'Content-Type: text/plain; charset=utf-8' \
    --data-binary "$message" "$DENTAL_BACKUP_ALERT_NTFY_URL" >/dev/null
fi
