#!/usr/bin/env bash
# Mailu health monitor: ports, containers, disk. Emails admin on problems.
# Installed by infra/deploy/mailserver-ops-install.sh ; cron every 15 min.
# Notification creds in /root/.mailnotify (chmod 600): fromaddr@domain,password
set -u

NOTIFY_FROM_ADDR="admin@allmodel.ru"
NOTIFY_FROM_PW=""
NOTIFY_TO="admin@allmodel.ru"
SMTP_HOST=127.0.0.1
SMTP_PORT=587

if [ -r /root/.mailnotify ]; then
  IFS=, read -r NOTIFY_FROM_ADDR NOTIFY_FROM_PW < /root/.mailnotify
fi

problems=""

# 1) Ports
for p in 25 143 587 993; do
  if ! timeout 5 bash -c "echo > /dev/tcp/127.0.0.1/$p" 2>/dev/null; then
    problems="$problems
- port $p is not accepting connections"
  fi
done

# 2) HTTPS mail web
if ! timeout 8 curl -s -o /dev/null -k https://127.0.0.1/admin/ -H 'Host: mail.allmodel.ru' 2>/dev/null; then
  problems="$problems
- https://mail.allmodel.ru (admin UI) unreachable"
fi

# 3) Disk usage (>90% on /)
use=$(df / | awk 'NR==2 {gsub("%","",$5); print $5}')
if [ "${use:-0}" -gt 90 ]; then
  problems="$problems
- disk usage on / is ${use}% (>90%)"
fi
# Mail store also on /
muse=$(df /opt/mailserver/mail | awk 'NR==2 {gsub("%","",$5); print $5}')
if [ "${muse:-0}" -gt 90 ]; then
  problems="$problems
- disk usage on mail store is ${muse}% (>90%)"
fi

# 4) Containers not running
cd /opt/mailserver || exit 0
for c in front redis imap smtp antispam admin webmail; do
  st=$(docker inspect -f '{{.State.Status}}' "mailserver-$c-1" 2>/dev/null || echo missing)
  if [ "$st" != "running" ]; then
    problems="$problems
- container mailserver-$c-1 is '$st'"
  fi
done

if [ -n "$problems" ]; then
  msg="Mailu health check FAILED at $(date -Is):$problems"
  echo "$msg"
  if [ -n "$NOTIFY_FROM_PW" ]; then
    python3 - "$NOTIFY_FROM_ADDR" "$NOTIFY_FROM_PW" "$SMTP_HOST" "$SMTP_PORT" "$NOTIFY_TO" <<PY 2>/dev/null
import smtplib, ssl, sys, time
fromaddr, pw, host, port, to = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5]
ctx = ssl._create_unverified_context()
s = smtplib.SMTP(host, port, timeout=20)
s.ehlo(); s.starttls(context=ctx); s.ehlo(); s.login(fromaddr, pw)
body = "$msg"
msg = ("From: %s\r\nTo: %s\r\nSubject: [Mailu] health check FAILED\r\nDate: %s\r\nContent-Type: text/plain; charset=utf-8\r\n\r\n%s" % (fromaddr, to, time.strftime('%a, %d %b %Y %H:%M:%S %z'), body)).encode("utf-8")
s.sendmail(fromaddr, [to], msg)
s.quit()
PY
    echo "notification sent to $NOTIFY_TO"
  else
    echo "no /root/.mailnotify credentials - notification skipped"
  fi
else
  echo "Mailu health check OK at $(date -Is)"
fi