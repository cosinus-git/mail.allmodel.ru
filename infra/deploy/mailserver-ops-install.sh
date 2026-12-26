#!/usr/bin/env bash
# Install backup + monitoring on the production host (idempotent).
# Usage: run as root on 137.22.146.47.
#   scp infra/mailserver/backup-mailu.sh infra/mailserver/monitor-mailu.sh to /tmp
#   MAILNOTIFY_FROM=admin@allmodel.ru MAILNOTIFY_PW=<pw> bash mailserver-ops-install.sh
# MAILNOTIFY_* are optional; without them alerts are logged but not emailed.
set -euo pipefail

APP=/opt/mailserver
mkdir -p "$APP"

cp /tmp/backup-mailu.sh  "$APP/backup-mailu.sh"
cp /tmp/monitor-mailu.sh "$APP/monitor-mailu.sh"
chmod +x "$APP/backup-mailu.sh" "$APP/monitor-mailu.sh"

# Notification credentials (secret file, mode 600). Never committed to git.
if [ -n "${MAILNOTIFY_FROM:-}" ] && [ -n "${MAILNOTIFY_PW:-}" ]; then
  printf '%s,%s' "$MAILNOTIFY_FROM" "$MAILNOTIFY_PW" > /root/.mailnotify
  chmod 600 /root/.mailnotify
  echo "wrote /root/.mailnotify ($MAILNOTIFY_FROM)"
else
  echo "MAILNOTIFY_* not set - alerts will be logged only"
fi

# Cron: backup daily 03:30, monitor every 15 min
mkdir -p /opt/mailserver/cron
cat > /opt/mailserver/cron/mailu.cron <<'EOF'
30 3 * * * root /opt/mailserver/backup-mailu.sh >> /var/log/mailu-backup.log 2>&1
*/15 * * * * root /opt/mailserver/monitor-mailu.sh >> /var/log/mailu-monitor.log 2>&1
EOF
cp /opt/mailserver/cron/mailu.cron /etc/cron.d/mailu
chmod 644 /etc/cron.d/mailu
echo "installed cron:"
cat /etc/cron.d/mailu

echo "=== dry-run monitor ==="
/opt/mailserver/monitor-mailu.sh || true
echo "=== prime backup (first run) ==="
/opt/mailserver/backup-mailu.sh || true
echo "=== done ==="