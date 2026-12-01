#!/usr/bin/env bash
# Daily TLS expiry check for the live site, run from coberadmin's crontab
# (no sudo needed):
#   15 9 * * * /home/coberadmin/cober-app/deploy/cert-check.sh >> /home/coberadmin/cert-check.log 2>&1
#
# Why this exists: certbot renews on its own, but when renewal fails it only
# says so in the systemd journal, which nobody reads. That's how the cert
# expired silently on 29 Nov 2026. This checks the certificate browsers are
# actually served (not certbot's view of it), so it also catches nginx
# not being reloaded after a successful renewal.
#
# Emails CERT_ALERT_TO via Resend (RESEND_API_KEY) once fewer than
# WARN_DAYS remain. Certbot renews at 30 days left, so an email means
# renewal has already failed for over a week and there are still ~3 weeks
# to fix it. Both settings are read from the app's .env.
set -euo pipefail

ENV_FILE="${ENV_FILE:-$HOME/cober-app/.env}"
DOMAIN="${DOMAIN:-dispatch.coberfreight.com.et}"
WARN_DAYS="${WARN_DAYS:-21}"

env_get() { grep -E "^$1=" "$ENV_FILE" | tail -n1 | cut -d= -f2- | sed -e 's/^"//' -e 's/"$//'; }
RESEND_API_KEY="$(env_get RESEND_API_KEY || true)"
CERT_ALERT_TO="$(env_get CERT_ALERT_TO || true)"
FROM="$(env_get SMTP_FROM || true)"
FROM="${FROM:-Cober Freight <noreply@dispatch.coberfreight.com.et>}"

stamp() { date '+%Y-%m-%d %H:%M'; }

end="$(echo | openssl s_client -connect "$DOMAIN:443" -servername "$DOMAIN" 2>/dev/null \
  | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2 || true)"

if [ -z "$end" ]; then
  days=-1
  detail="Could not read the certificate from https://$DOMAIN (site down, or TLS broken)."
else
  days=$(( ( $(date -d "$end" +%s) - $(date +%s) ) / 86400 ))
  detail="The certificate for https://$DOMAIN expires on $end ($days days left)."
fi

if [ "$days" -ge "$WARN_DAYS" ]; then
  echo "$(stamp) ok: $DOMAIN has $days days left"
  exit 0
fi

echo "$(stamp) WARN: $detail"
if [ -z "$RESEND_API_KEY" ] || [ -z "$CERT_ALERT_TO" ]; then
  echo "$(stamp) cannot email: set RESEND_API_KEY and CERT_ALERT_TO in $ENV_FILE"
  exit 1
fi

text="$detail

Automatic renewal has probably failed. On the server, check:
  sudo journalctl -u certbot.service -n 50
  sudo certbot renew --dry-run
Runbook: deploy/README.md, section \"Certificate renewal\"."

# jq isn't installed on the box; python3 is, and does the JSON escaping.
body="$(FROM="$FROM" TO="$CERT_ALERT_TO" SUBJ="[Cober Freight] TLS certificate: $days days left" TEXT="$text" \
  python3 -c 'import json,os; print(json.dumps({"from":os.environ["FROM"],"to":[os.environ["TO"]],"subject":os.environ["SUBJ"],"text":os.environ["TEXT"]}))')"

curl -sS --fail-with-body -m 30 https://api.resend.com/emails \
  -H "Authorization: Bearer $RESEND_API_KEY" -H "Content-Type: application/json" \
  -d "$body"
echo
echo "$(stamp) alert emailed to $CERT_ALERT_TO"
