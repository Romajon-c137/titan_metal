#!/bin/sh
set -eu

CRM_DIR=/opt/crm
PBX_ETC=/etc/titan-pbx
PBX_LIB=/usr/local/lib/titan-pbx-sync
PBX_STATE=/var/lib/titan-pbx-sync
PBX_USER=titan-pbx-sync
PBX_DB_USER=titan_cdr_ro

if ! id "$PBX_USER" >/dev/null 2>&1; then
  useradd --system --home-dir "$PBX_STATE" --shell /usr/sbin/nologin "$PBX_USER"
fi
usermod -a -G asterisk "$PBX_USER"
install -d -m 0750 -o "$PBX_USER" -g "$PBX_USER" "$PBX_ETC" "$PBX_LIB" "$PBX_STATE"

db_password=$(openssl rand -hex 24)
mysql --batch --skip-column-names <<SQL
CREATE USER IF NOT EXISTS '${PBX_DB_USER}'@'localhost' IDENTIFIED BY '${db_password}';
ALTER USER '${PBX_DB_USER}'@'localhost' IDENTIFIED BY '${db_password}';
REVOKE ALL PRIVILEGES, GRANT OPTION FROM '${PBX_DB_USER}'@'localhost';
GRANT SELECT ON asteriskcdrdb.cdr TO '${PBX_DB_USER}'@'localhost';
FLUSH PRIVILEGES;
SQL

cat >"$PBX_ETC/cdr.cnf" <<EOF
[client]
user=${PBX_DB_USER}
password=${db_password}
host=localhost
EOF
chown "$PBX_USER:$PBX_USER" "$PBX_ETC/cdr.cnf"
chmod 0600 "$PBX_ETC/cdr.cnf"

if grep -q '^PBX_IMPORT_TOKEN=' "$CRM_DIR/.env"; then
  import_token=$(sed -n 's/^PBX_IMPORT_TOKEN=//p' "$CRM_DIR/.env" | tail -n 1)
else
  import_token=$(openssl rand -hex 32)
  printf '\nPBX_IMPORT_TOKEN=%s\n' "$import_token" >>"$CRM_DIR/.env"
fi
cat >"$PBX_ETC/sync.env" <<EOF
PBX_IMPORT_TOKEN=${import_token}
PBX_ORGANIZATION_SLUG=demo
EOF
chown "$PBX_USER:$PBX_USER" "$PBX_ETC/sync.env"
chmod 0600 "$PBX_ETC/sync.env"

install -m 0755 -o root -g root "$CRM_DIR/ops/pbx-sync.py" "$PBX_LIB/sync.py"
install -m 0755 -o root -g root "$CRM_DIR/ops/pbx-routing-sync.py" "$PBX_LIB/routing-sync.py"
install -m 0644 -o root -g root "$CRM_DIR/ops/titan-pbx-sync.service" /etc/systemd/system/titan-pbx-sync.service
install -m 0644 -o root -g root "$CRM_DIR/ops/titan-pbx-sync.timer" /etc/systemd/system/titan-pbx-sync.timer
install -m 0644 -o root -g root "$CRM_DIR/ops/titan-pbx-routing-sync.service" /etc/systemd/system/titan-pbx-routing-sync.service
install -m 0644 -o root -g root "$CRM_DIR/ops/titan-pbx-routing-sync.timer" /etc/systemd/system/titan-pbx-routing-sync.timer

# The CLI socket is the narrow interface used by the non-root synchronizer.
sed -i \
  -e 's/^;astctlpermissions = 0660$/astctlpermissions = 0660/' \
  -e 's/^;astctlowner = root$/astctlowner = asterisk/' \
  -e 's/^;astctlgroup = apache$/astctlgroup = asterisk/' \
  /etc/asterisk/asterisk.conf
chmod g+w /run/asterisk/asterisk.ctl

# CRM routes are stored in STICKY_MANUAL. A locked route must never fall back
# to another employee when its assigned extension does not answer.
sed -i \
  's/GotoIf(\$\["${STICKY_AGENT}"="202"\]?fallback203:done)/GotoIf($["${STICKY_LOCKED}"="0" \& "${STICKY_AGENT}"="202"]?fallback203:done)/' \
  /etc/asterisk/extensions_custom.conf
/usr/sbin/asterisk -rx 'dialplan reload'
systemctl daemon-reload
systemctl enable --now titan-pbx-sync.timer titan-pbx-routing-sync.timer

unset db_password import_token
