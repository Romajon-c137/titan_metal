#!/bin/sh
set -eu
umask 077
mode=${1:-status}
case "$mode" in status|clear|resume) ;; *) exit 2 ;; esac
cd /opt/crm
exec 9>/opt/crm/telegram-control/action.lock
flock -n 9 || exit 3
run_action() {
    docker compose -f compose.prod.yaml exec -T -e CONTROL_MODE="$mode" -e CONTROL_ORG_ID="$CONTROL_ORG_ID" web python manage.py shell < /opt/crm/telegram-control/database_action.py
}
if [ "$mode" = status ]; then run_action; exit; fi
if [ "$mode" = resume ]; then run_action; exit; fi
backup=/opt/crm/backups/telegram-reset-$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$backup"
# Block all concurrent writers and queued sends while the snapshot and reset run.
docker compose -f compose.prod.yaml stop web worker beat >/dev/null
restart() { docker compose -f compose.prod.yaml up -d --no-deps web worker beat >/dev/null; }
trap restart EXIT
docker exec crm-db-1 sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$backup/database.dump"
test -s "$backup/database.dump"
media=/var/lib/docker/volumes/crm_chat_media/_data
test "$(realpath "$media")" = /var/lib/docker/volumes/crm_chat_media/_data
tar -czf "$backup/media.tar.gz" -C "$media" .
test -s "$backup/media.tar.gz"
tar -tzf "$backup/media.tar.gz" >/dev/null
docker exec -i crm-db-1 pg_restore --list < "$backup/database.dump" >/dev/null
docker compose -f compose.prod.yaml run --rm --no-deps -T -e CONTROL_MODE=clear -e CONTROL_ORG_ID="$CONTROL_ORG_ID" web python manage.py shell < /opt/crm/telegram-control/database_action.py > "$backup/reset-result.txt"
cat "$backup/reset-result.txt"
grep -qx RESET_COMPLETE "$backup/reset-result.txt"
# Files stay in the protected backup. Delete only media owned by removed orders/chats.
# The production media volume is dedicated to this organization's CRM.
find "$media" -mindepth 1 -maxdepth 1 -exec rm -rf -- {} +
printf 'BACKUP=%s\n' "$backup"
