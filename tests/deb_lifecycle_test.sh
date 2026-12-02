#!/bin/bash
# Tlania PBX
# Open Source IP Telephony and Unified Communications
# https://github.com/tlaniapbx
# Based on Issabel 5
#
# Copyright (C) 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
#
# This program is free software; you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation; either version 2 of the License, or
# (at your option) any later version.
#
# This program is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
#
# SPDX-FileCopyrightText: 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
# SPDX-License-Identifier: GPL-2.0-or-later
# shellcheck disable=SC2016  # check() evalúa el texto de su condición más adelante, con eval
# tlania-firstboot instalado, como root, con el .deb construido de
# $TLANIA_DEB_DIR y dpkg:
#  1. instalación limpia: /etc/tlania.conf se crea 0600 (solo la línea predeterminada cyrususerpwd cuando
#     MariaDB ya tiene su base de datos del sistema), pending activado, "tlania-firstboot --needed"
#     verdadero, SQL de compatibilidad encolado mientras MariaDB no tenga asteriskcdrdb, ambas unidades habilitadas y,
#     bajo systemd, sin iniciar;
#  2. asteriskcdrdb presente en el directorio de datos de MariaDB: el SQL de compatibilidad no se encola;
#     un enlace simbólico plantado en el archivo encolado se reemplaza, nunca se sigue, y un spool que otros
#     puedan escribir no se usa;
#  3. actualización (una versión superior reempaquetada) en un sistema configurado: pending no se activa de nuevo,
#     "--needed" falso, /etc/tlania.conf idéntico byte por byte, el SQL de compatibilidad no se encola (solo el
#     primer arranque aplica el spool); con MariaDB activo se elimina un root@'%' implícito,
#     y un fallo al eliminarlo no hace fallar la actualización; a un archivo sin cyrususerpwd se le agrega
#     la línea predeterminada, como hacía el RPM;
#  4. remove: los archivos de unidad desaparecen (sus enlaces de habilitación permanecen hasta purge, como hace dh_installsystemd),
#     los marcadores, el spool, el archivo de respuestas y /etc/tlania.conf se conservan;
#  5. purge: desaparecen los enlaces de habilitación, /var/lib/tlania-firstboot, el archivo de respuestas
#     (/etc/tlania-firstboot.answers, contraseñas en texto plano) y el SQL encolado, el spool
#     se conserva mientras haya otro archivo en cola y se elimina cuando queda vacío, /etc/tlania.conf se conserva.
# El paquete queda instalado y /etc/tlania.conf, el archivo de respuestas, los marcadores y el spool se restauran
# al salir. Se ejecuta en CI (.github/ci/asroot) sin systemd como PID 1; las comprobaciones de "no iniciado"
# necesitan systemd y se ejecutan en un contenedor tlania/base:deb13.
set -u
top=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS: $*"; }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; return 1; fi; }
finish() { echo "tests: pass=$pass fail=$fail"; [ "$fail" -eq 0 ]; exit $?; }

P=tlania-firstboot
[ "$(id -u)" = 0 ] || { bad "runs as root (.github/ci/asroot)"; finish; }
[ -n "${TLANIA_DEB_DIR:-}" ] || { bad "TLANIA_DEB_DIR names the directory of the built packages"; finish; }
ver=$(dpkg-parsechangelog -l "$top/debian/changelog" -S Version 2>/dev/null)
deb=$TLANIA_DEB_DIR/${P}_${ver}_all.deb
[ -n "$ver" ] && [ -f "$deb" ] || { bad "built package ${P}_${ver:-?}_all.deb in $TLANIA_DEB_DIR"; finish; }
status() { dpkg-query -W -f='${db:Status-Status}' "$P" 2>/dev/null; }
[ "$(status)" = installed ] || { bad "$P installed before the test (deb13.sh install step)"; finish; }

conf=/etc/tlania.conf
answers=/etc/tlania-firstboot.answers
state=/var/lib/tlania-firstboot
spool=/var/spool/tlania-mysqldbscripts
sql=$spool/02-asteriskuser-password.sql
step=/usr/libexec/tlania-firstboot/tlania-firstboot
# shellcheck disable=SC2034  # se usa en las condiciones de check (eval)
compat=/usr/share/tlania-firstboot/compat-dbscripts/02-asteriskuser-password.sql
units="tlania-firstboot.service amportal-reload.service"
T=$(mktemp -d)

# el estado del administrador, que se restaura al salir (la prueba también se ejecuta en un sistema de laboratorio)
[ -e "$conf" ] && cp -a "$conf" "$T/conf.orig"
[ -e "$answers" ] && cp -a "$answers" "$T/answers.orig"
[ -d "$state" ] && cp -a "$state" "$T/state.orig"
mkdir -p "$T/spool.orig"
[ -d "$spool" ] && find "$spool" -mindepth 1 -maxdepth 1 ! -name "$(basename "$sql")" -exec mv -t "$T/spool.orig" {} +
fakedb=
restore() {
    [ -n "$fakedb" ] && rmdir "$fakedb" 2>/dev/null
    dpkg --purge "$P" >/dev/null 2>&1
    if [ -e "$T/conf.orig" ]; then cp -a "$T/conf.orig" "$conf"; else rm -f "$conf"; fi
    if [ -e "$T/answers.orig" ]; then cp -a "$T/answers.orig" "$answers"; else rm -f "$answers"; fi
    dpkg -i "$deb" >/dev/null 2>&1 || echo "WARNING: final reinstall of $deb failed"
    if [ -d "$T/state.orig" ]; then rm -rf "$state"; cp -a "$T/state.orig" "$state"; fi
    mkdir -p "$spool"; find "$T/spool.orig" -mindepth 1 -maxdepth 1 -exec mv -t "$spool" {} +
    rm -rf "$T"
}
trap restore EXIT

datadir=$(mariadbd --verbose --help 2>/dev/null | awk '$1 == "datadir" { print $2; exit }')
datadir=${datadir%/}
systemd_up() { [ -d /run/systemd/system ]; }
enabled() { [ -L "/etc/systemd/system/default.target.wants/$1" ]; }
needed() { "$step" --needed; }
[ -e /installamp ] && echo "NOTE: /installamp exists: --needed is true for it as well"

# 1. instalación limpia
dpkg --purge "$P" >/dev/null 2>&1
rm -f "$conf"; rm -rf "$state"
out=$(dpkg -i "$deb" 2>&1); rc=$?
check "clean install: dpkg -i exits 0" '[ $rc = 0 ] && [ "$(status)" = installed ]' || echo "$out" | tail -20
check "clean install: /etc/tlania.conf created root:root 0600" '[ "$(stat -c "%U:%G %a" "$conf")" = "root:root 600" ]'
if [ -n "$datadir" ] && [ -d "$datadir/mysql" ]; then
    check "clean install with MariaDB initialised: only the default cyrususerpwd line" '[ "$(cat "$conf")" = "cyrususerpwd=tlania" ]'
else
    check "clean install without MariaDB data: /etc/tlania.conf empty" '[ ! -s "$conf" ]'
fi
check "clean install: pending marker set" '[ -f "$state/pending" ]'
check "clean install: tlania-firstboot --needed is true" 'needed'
check "state directory root:root 0700 through dpkg-statoverride (R7)" \
    '[ "$(stat -c "%U:%G %a" "$state")" = "root:root 700" ] && dpkg-statoverride --list "$state" | grep -qE "^root root 0?700 "'
check "firewall-pending and installamp-attempts not created by the package" '[ ! -e "$state/firewall-pending" ] && [ ! -e "$state/installamp-attempts" ]'
if [ -z "$datadir" ] || [ ! -d "$datadir/asteriskcdrdb" ]; then
    check "compat SQL queued (no asteriskcdrdb in ${datadir:-an unknown data directory})" 'cmp -s "$sql" /usr/share/tlania-firstboot/compat-dbscripts/02-asteriskuser-password.sql'
fi
for u in $units; do
    check "$u enabled (default.target.wants)" 'enabled "$u"'
    if systemd_up; then
        check "$u not started by the package" \
            '[ "$(systemctl show -p ExecMainStartTimestampMonotonic --value "$u")" = 0 ] && ! systemctl -q is-active "$u"'
    fi
done
systemd_up || echo "NOTE: systemd is not PID 1: the 'not started' checks run in a tlania/base:deb13 container"

# 2. asteriskcdrdb presente: nada se encola
if [ -n "$datadir" ] && [ -d "$datadir" ] && [ ! -e "$datadir/asteriskcdrdb" ]; then
    fakedb=$datadir/asteriskcdrdb
    mkdir "$fakedb"; rm -f "$sql"
    out=$(dpkg -i "$deb" 2>&1); rc=$?
    check "asteriskcdrdb in $datadir: compat SQL not queued" '[ $rc = 0 ] && [ ! -e "$sql" ]' || echo "$out" | tail -20
    rmdir "$fakedb"; fakedb=
else
    echo "NOTE: MariaDB data directory unknown or asteriskcdrdb exists: step 2 not run"
fi

# 2b. seguridad de root: un enlace simbólico plantado en el archivo encolado se reemplaza, nunca se
#     sigue; un spool que otros puedan escribir no se usa
cdb_missing() { [ -z "$datadir" ] || [ ! -d "$datadir/asteriskcdrdb" ]; }
if cdb_missing && [ -e "$state/pending" ]; then
    echo victim > "$T/victim"
    rm -f "$sql"; ln -s "$T/victim" "$sql"
    out=$(dpkg -i "$deb" 2>&1); rc=$?
    check "symlink planted at the queued SQL: replaced by the file, its target untouched" \
        '[ $rc = 0 ] && [ ! -L "$sql" ] && cmp -s "$sql" "$compat" && [ "$(cat "$T/victim")" = victim ]' || echo "$out" | tail -20
    chmod 0777 "$spool"; rm -f "$sql"
    out=$(dpkg -i "$deb" 2>&1); rc=$?
    check "spool writable by others: nothing queued, reported, install still exits 0" \
        '[ $rc = 0 ] && [ ! -e "$sql" ] && grep -q "compat SQL is not queued" <<< "$out"' || echo "$out" | tail -20
    chmod 0755 "$spool"
    dpkg -i "$deb" >/dev/null 2>&1
fi

# 3. actualización en un sistema configurado
dpkg-deb -R "$deb" "$T/up"
sed -i "s/^Version: .*/Version: ${ver}.1/" "$T/up/DEBIAN/control"
dpkg-deb -b "$T/up" "$T/up.deb" >/dev/null
printf 'mysqlrootpwd=not-the-password\ncyrususerpwd=secret\n' > "$conf"; chmod 0600 "$conf"
cp -a "$conf" "$T/conf.configured"
rm -f "$state/pending"
[ -f "$sql" ] && mv "$sql" "$T/queued.sql"
sock=/run/mysqld/mysqld.sock
# MariaDB activo: un root@'%' implícito con el hash de root@localhost, como lo dejaban las versiones anteriores
# (root llega a MariaDB mediante su unix_socket, así que la contraseña del archivo no importa)
planted=
if [ -S "$sock" ] && mariadb -u root -Nse "select 1" >/dev/null 2>&1 \
        && [ "$(mariadb -u root -Nse "select count(*) from mysql.user where User='root' and Host='%'")" = 0 ]; then
    a=$(mariadb -u root -Nse "select authentication_string from mysql.user where User='root' and Host='localhost'")
    if [ -n "$a" ] && mariadb -u root -e "CREATE USER 'root'@'%' IDENTIFIED VIA mysql_native_password USING '$a'" 2>/dev/null; then
        planted=1
    fi
fi
out=$(dpkg -i "$T/up.deb" 2>&1); rc=$?
if cdb_missing; then
    # solo el primer arranque aplica el spool; un sistema configurado nunca encola
    check "configured system without asteriskcdrdb: compat SQL not queued, applied or reported (F5)" \
        '[ ! -e "$sql" ] && grep -qE "compat grants of asteriskuser (applied|were not applied)" <<< "$out"'
fi
[ -f "$T/queued.sql" ] && mv "$T/queued.sql" "$sql"
check "upgrade to ${ver}.1 exits 0" \
    '[ $rc = 0 ] && [ "$(dpkg-query -W -f="\${Version}" "$P")" = "${ver}.1" ]' || echo "$out" | tail -20
check "upgrade on a configured system: pending not set again" '[ ! -e "$state/pending" ]'
[ -e /installamp ] || check "upgrade on a configured system: tlania-firstboot --needed is false" '! needed'
check "upgrade: /etc/tlania.conf byte-identical" 'cmp -s "$conf" "$T/conf.configured"'
if [ -n "$planted" ]; then
    check "MariaDB up: the implicit root@'%' dropped at the end of configure (RPM %posttrans)" \
        'grep -q "Dropped implicit MariaDB account" <<< "$out" && [ "$(mariadb -u root -Nse "select count(*) from mysql.user where User='"'"'root'"'"' and Host='"'"'%'"'"'")" = 0 ]'
elif [ ! -S "$sock" ]; then
    check "MariaDB down: the drop is not attempted" '! grep -qi "implicit" <<< "$out"'
else
    echo "NOTE: MariaDB up but root@'%' could not be planted: the drop itself is not checked"
fi
# un fallo al eliminar nunca hace fallar el paquete (dpkg restablece PATH, así que el fallo se provoca
# desempaquetando y quitando el bit de ejecución antes de configure)
if [ -S "$sock" ]; then
    dpkg --unpack "$T/up.deb" >/dev/null 2>&1
    chmod 0644 /usr/bin/tlania-admin-passwords
    out=$(dpkg --configure "$P" 2>&1); rc=$?
    chmod 0755 /usr/bin/tlania-admin-passwords
    check "a failing implicit-root drop is reported and configure still exits 0" \
        '[ $rc = 0 ] && [ "$(status)" = installed ] && grep -q "drop-implicit-remote-root failed" <<< "$out"'
fi
printf 'mysqlrootpwd=not-the-password' > "$conf"
out=$(dpkg -i "$T/up.deb" 2>&1); rc=$?
check "upgrade, no cyrususerpwd: the default line appended, the rest kept" \
    '[ $rc = 0 ] && [ "$(cat "$conf")" = "$(printf "mysqlrootpwd=not-the-password\ncyrususerpwd=tlania")" ]'

# 4. remove
cp -a "$T/conf.configured" "$conf"
touch "$state/firewall-pending"
( umask 077; printf 'TLANIA_MARIADB_PASSWORD=a\nTLANIA_ADMIN_PASSWORD=b\n' > "$answers" )
out=$(dpkg -r "$P" 2>&1); rc=$?
check "remove exits 0, package in config-files" '[ $rc = 0 ] && [ "$(status)" = config-files ]' || echo "$out" | tail -20
# Debian conserva los enlaces de habilitación de una unidad eliminada hasta purge (dh_installsystemd); con el
# archivo de la unidad ausente no se ejecuta nada en el arranque
for u in $units; do
    check "remove: $u unit file gone, never run at boot" '[ ! -e "/usr/lib/systemd/system/$u" ]'
done
check "remove: markers kept (firewall-pending)" '[ -f "$state/firewall-pending" ]'
check "remove: /etc/tlania.conf kept byte-identical" 'cmp -s "$conf" "$T/conf.configured"'
check "remove: queued compat SQL kept" '[ -f "$sql" ]'
check "remove: the answers file kept (the first boot resumes from it)" '[ -f "$answers" ]'

# 5. purge: el spool permanece mientras haya otro archivo en cola y desaparece cuando queda vacío
touch "$spool/zz-other.sql"
out=$(dpkg --purge "$P" 2>&1); rc=$?
check "purge exits 0, package gone" '[ $rc = 0 ] && [ -z "$(status)" ]' || echo "$out" | tail -20
for u in $units; do
    check "purge: enable link of $u removed" '! enabled "$u"'
done
check "purge: /var/lib/tlania-firstboot and its statoverride removed" '[ ! -e "$state" ] && ! dpkg-statoverride --list "$state" >/dev/null 2>&1'
check "purge: the queued compat SQL removed, another queued file and the spool kept" '[ ! -e "$sql" ] && [ -f "$spool/zz-other.sql" ]'
check "purge: /etc/tlania.conf kept byte-identical" 'cmp -s "$conf" "$T/conf.configured"'
check "purge: the answers file (plaintext passwords) removed" '[ ! -e "$answers" ]'
rm -f "$spool/zz-other.sql"
dpkg -i "$deb" >/dev/null 2>&1
# shellcheck disable=SC2034  # rc se lee en la condición de check (eval)
dpkg --purge "$P" >/dev/null 2>&1; rc=$?
check "purge with nothing else queued: spool removed" '[ $rc = 0 ] && [ ! -e "$spool" ]'
check "purge: /etc/tlania.conf still there" '[ -f "$conf" ]'
finish
