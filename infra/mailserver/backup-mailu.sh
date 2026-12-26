#!/usr/bin/env bash
# Mailu backup via rsync to /backup/mailu.
# Installed by infra/deploy/mailserver-ops-install.sh on the production host.
# Backs up: mail data (IMAP stores), queues, sqlite DB, DKIM keys, filter/rspamd,
# webmail data, redis, plus the letsencrypt cert used for mail TLS.
# Usage: /opt/mailserver/backup-mailu.sh [quiet]
set -u

ROOT=/opt/mailserver
BACKUP=/backup/mailu
KEEP=14                      # rotate backups older than this many days
RSYNC_OPTS="-a --del --stats"

mkdir -p "$BACKUP"
if [ ! -d "$BACKUP/certs" ]; then
  mkdir -p "$BACKUP/certs"
fi

echo "== Mailu backup started $(date -Is) =="

# Core mail data
rsync $RSYNC_OPTS "$ROOT/mail/"   "$BACKUP/mail/"
rsync $RSYNC_OPTS "$ROOT/data/"   "$BACKUP/data/"
rsync $RSYNC_OPTS "$ROOT/dkim/"   "$BACKUP/dkim/"
rsync $RSYNC_OPTS "$ROOT/filter/" "$BACKUP/filter/"
rsync $RSYNC_OPTS "$ROOT/webmail/" "$BACKUP/webmail/"
# Queue is transient runtime data; skip mailqueue by default (small value).
# Redis snapshot
rsync $RSYNC_OPTS "$ROOT/redis/"  "$BACKUP/redis/"

# TLS certificates used by mail.front (live mail.allmodel.ru bundle)
if [ -d /etc/letsencrypt/live/mail.allmodel.ru ]; then
  rsync $RSYNC_OPTS /etc/letsencrypt/archive/ "$BACKUP/certs/archive/"
  rsync $RSYNC_OPTS /etc/letsencrypt/live/ "$BACKUP/certs/live/"
  rsync $RSYNC_OPTS /etc/letsencrypt/renewal/mail.allmodel.ru.conf "$BACKUP/certs/" 2>/dev/null || true
fi

# Configuration snapshot (mailu.env copy is intentionally kept out of git)
cp "$ROOT/mailu.env" "$BACKUP/mailu.env.$(date +%Y%m%d)"

# Rotate old backups
find "$BACKUP" -maxdepth 1 -name 'mailu.env.*' -mtime +"$KEEP" -delete

echo "== Mailu backup finished $(date -Is) =="
du -sh "$BACKUP" 2>/dev/null | head -1