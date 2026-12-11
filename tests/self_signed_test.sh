#!/usr/bin/env bash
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
# generate_self_signed.sh: el par TLS autofirmado del servidor web.
#  - las rutas y la unidad del servidor web provienen de la capa de plataforma (file.tls_key, file.tls_cert,
#    dir.tls, unit.apache), leída mediante /usr/share/tlania/platform.sh;
#  - primera ejecución: dir.tls se crea 0755, la llave 0640 con grupo ssl-cert (nunca legible por
#    otros, ni siquiera por un instante), certificado con extendedKeyUsage serverAuth,clientAuth
#    dado en la línea de comandos: el openssl.cnf del sistema no se edita; la unidad del servidor web
#    (platform_unit apache) se recarga con systemctl reload-or-restart;
#  - el grupo de la llave es group.tls_key de la capa (ssl-cert en Debian 13);
#  - justo después de un par nuevo, el sitio HTTPS de Tlania (file.apache_ssl_vhost, tlania-ssl) se
#    habilita con a2ensite antes de la recarga; sin el archivo del sitio no se habilita;
#  - nueva ejecución: se conserva el par existente, no se recarga ni habilita nada, y un par existente
#    sale con 0 incluso cuando la capa no tiene file.apache_ssl_vhost;
#  - una recarga o a2ensite fallida se informa en stderr con salida 3, el par permanece;
#  - dos ejecuciones en dos raíces producen dos llaves distintas; no se escribe nada fuera de la raíz;
#  - sin el grupo ssl-cert: falla con un mensaje, no queda ningún archivo de llave;
#  - una clave ausente en los datos de plataforma: salida 2, no se crea nada.
# Ejecuta una copia del script cuya ruta de platform.sh apunta al checkout hermano
# ../tlania-config_helpers (patrón de entorno aislado), con programas simulados; cualquier usuario, sin red.
set -uo pipefail
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
script=$root/generate_self_signed.sh
cfg=${TLANIA_CONFIG_HELPERS:-$root/../tlania-config_helpers}
layer_sh=$cfg/platform/platform.sh
layer_conf=$cfg/platform/platform.d/debian13.conf
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*"; }

if [ ! -f "$layer_sh" ] || [ ! -f "$layer_conf" ]; then
    echo "FAIL the platform layer is not at $cfg/platform (clone tlania-config_helpers next to this repository or set TLANIA_CONFIG_HELPERS)"
    exit 1
fi
command -v openssl >/dev/null || { echo "FAIL openssl is needed by this test"; exit 1; }

tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/fr"
fr=$tmp/fr
# copia del script: la ruta instalada de la capa se sustituye por el checkout hermano
sed "s|/usr/share/tlania/platform.sh|$layer_sh|g" "$script" > "$tmp/gss.sh"

# datos de plataforma: valores de Debian con las rutas TLS movidas a la raíz falsa
sed -e "s|^dir.tls=.*|dir.tls=$fr/etc/ssl/tlania|" \
    -e "s|^file.tls_cert=.*|file.tls_cert=$fr/etc/ssl/tlania/tlania.crt|" \
    -e "s|^file.tls_key=.*|file.tls_key=$fr/etc/ssl/tlania/tlania.key|" \
    -e "s|^file.apache_ssl_vhost=.*|file.apache_ssl_vhost=$fr/etc/apache2/sites-available/tlania-ssl.conf|" \
    "$layer_conf" > "$tmp/platform.conf"
grep -v '^file.tls_key=' "$tmp/platform.conf" > "$tmp/platform-nokey.conf"
grep -v '^file.apache_ssl_vhost=' "$tmp/platform.conf" > "$tmp/platform-novhost.conf"
sed 's|^group.tls_key=.*|group.tls_key=tlskeygrp|' "$tmp/platform.conf" > "$tmp/platform-group.conf"

# los stubs agregan "<nombre> <argv>" a $LOG; SYSTEMCTL_RC / A2ENSITE_RC los hacen fallar
for c in systemctl chgrp chown a2ensite; do
    v=$(echo "$c" | tr a-z A-Z)_RC
    printf '#!/bin/bash\necho "%s $*" >> "$LOG"\n[ "${%s:-0}" = 0 ] || { echo "%s failed" >&2; exit "$%s"; }\nexit 0\n' \
        "$c" "$v" "$c" "$v" > "$tmp/bin/$c"
done
# getent group ssl-cert: NO_SSLCERT=1 simula un sistema sin el grupo
printf '#!/bin/bash\necho "getent $*" >> "$LOG"\n[ -n "${NO_SSLCERT:-}" ] && exit 2\necho "$2:x:102:"\n' > "$tmp/bin/getent"
# hostname: nombre corto; hostname -f: nombre completo del resolvedor (FQDN_STUB, por omisión el mismo)
printf '#!/bin/bash\nif [ "${1-}" = -f ]; then printf "%%s\\n" "${FQDN_STUB-${HOSTNAME_STUB-pbx.example.test}}"; exit "${FQDN_RC:-0}"; fi\nprintf "%%s\\n" "${HOSTNAME_STUB-pbx.example.test}"\n' > "$tmp/bin/hostname"
chmod +x "$tmp/bin/"*

run() { # [VAR=valor ...] se pasan en el entorno
    : > "$tmp/log"
    out=$(env LOG="$tmp/log" HOME="$tmp/home" PATH="$tmp/bin:$PATH" TLANIA_PLATFORM_FILE="${PF:-$tmp/platform.conf}" \
        "$@" bash "$tmp/gss.sh" 2>&1)
    rc=$?
    log=$(cat "$tmp/log")
}
key=$fr/etc/ssl/tlania/tlania.key; crt=$fr/etc/ssl/tlania/tlania.crt
vhost=$fr/etc/apache2/sites-available/tlania-ssl.conf
mkdir -p "$(dirname "$vhost")"; : > "$vhost"

grep -v '^[[:space:]]*#' "$script" | grep -q 'openssl.cnf' && bad "the script still uses openssl.cnf by path" \
    || ok "the system openssl.cnf is not named, so not edited"
grep -qE '(^|[[:space:]])sed[[:space:]]' "$script" && bad "the script still runs sed" || ok "no sed on system files"
grep -qE '/etc/pki|httpd' "$script" && bad "EL path or unit left in the script" || ok "no /etc/pki path or httpd unit"

# 1. primera ejecución
run
[ "$rc" = 0 ] && ok "first run exits 0" || bad "first run rc $rc: $out"
[ -f "$key" ] && [ -f "$crt" ] && ok "key and certificate written at file.tls_key / file.tls_cert" || bad "pair missing: $(ls -lR "$fr")"
[ "$(stat -c %a "$fr/etc/ssl/tlania" 2>/dev/null)" = 755 ] && ok "dir.tls created with mode 0755" \
    || bad "dir.tls mode $(stat -c %a "$fr/etc/ssl/tlania" 2>/dev/null)"
[ "$(stat -c %a "$key" 2>/dev/null)" = 640 ] && ok "key mode 0640" || bad "key mode $(stat -c %a "$key" 2>/dev/null)"
grep -qx "chgrp ssl-cert $fr/etc/ssl/tlania/.tlania-key.[A-Za-z0-9]*" <<< "$log" \
    && ok "key group set to ssl-cert on the temporary file, before it is renamed into place" || bad "chgrp: $log"
grep -qx "systemctl reload-or-restart apache2.service" <<< "$log" \
    && ok "web server reloaded through the layer unit (platform_unit apache = apache2.service)" || bad "reload: $log"
[ "$(grep -E '^(a2ensite|systemctl)' <<< "$log")" = "$(printf 'a2ensite -q tlania-ssl\nsystemctl reload-or-restart apache2.service')" ] \
    && ok "HTTPS site tlania-ssl (file.apache_ssl_vhost) enabled, then the web server reloaded" \
    || bad "a2ensite before reload: $log"
txt=$(openssl x509 -in "$crt" -noout -text 2>/dev/null)
grep -q 'TLS Web Server Authentication, TLS Web Client Authentication' <<< "$txt" \
    && ok "certificate has extendedKeyUsage serverAuth,clientAuth" || bad "no EKU: $txt"
grep -q 'CA:FALSE' <<< "$txt" && ok "certificate is not a CA (v3_req)" || bad "basicConstraints: $txt"
grep -q 'CN *= *pbx.example.test' <<< "$txt" && ok "CN is the host name" || bad "subject: $(grep Subject: <<< "$txt")"
grep -A1 'X509v3 Subject Alternative Name' <<< "$txt" | grep -q 'DNS:pbx.example.test' \
    && ok "subjectAltName DNS:<host name> (browsers ignore the CN)" || bad "no subjectAltName: $txt"
pub=$(openssl x509 -in "$crt" -noout -pubkey 2>/dev/null)
[ -n "$pub" ] && [ "$pub" = "$(openssl pkey -in "$key" -pubout 2>/dev/null)" ] \
    && ok "certificate matches the key" || bad "certificate and key do not match"
[ -z "$(find "$fr" -name '.tlania-*' 2>/dev/null)" ] && ok "no temporary file left" || bad "temporary files: $(find "$fr" -name '.tlania-*')"

# 2. nueva ejecución: se conserva el par existente, no se reinicia nada
k1=$(cat "$key"); c1=$(cat "$crt")
sum1=$(find "$fr" -printf '%p %m %s %T@\n' | sort | md5sum)
run
[ "$rc" = 0 ] && [ "$(cat "$key")" = "$k1" ] && [ "$(cat "$crt")" = "$c1" ] && ok "re-run: existing pair kept, exit 0" \
    || bad "re-run: rc $rc, pair changed"
grep -qE '^(systemctl|a2ensite)' <<< "$log" && bad "re-run restarted or enabled something: $log" \
    || ok "re-run: nothing restarted, site not enabled again"
[ "$(find "$fr" -printf '%p %m %s %T@\n' | sort | md5sum)" = "$sum1" ] \
    && ok "re-run: nothing in the root changed (paths, modes, sizes, times)" || bad "re-run changed the root"

# 2a. par existente, capa sin file.apache_ssl_vhost (o cualquier clave leída después de la comprobación):
#     un sistema configurado sigue saliendo con 0 y no toca nada
PF=$tmp/platform-novhost.conf run
[ "$rc" = 0 ] && [ "$(cat "$key")" = "$k1" ] && ! grep -qE '^(systemctl|a2ensite)' <<< "$log" \
    && ok "existing pair, no file.apache_ssl_vhost in the layer: exit 0, nothing done" || bad "existing pair, no vhost key: rc $rc $out"

# 2c. una segunda raíz: una llave distinta (par por instalación, nunca uno distribuido o reutilizado)
fr2=$tmp/fr2; mkdir -p "$fr2"
sed "s|$fr/|$fr2/|g" "$tmp/platform.conf" > "$tmp/platform-fr2.conf"
PF=$tmp/platform-fr2.conf run
[ "$rc" = 0 ] && [ -f "$fr2/etc/ssl/tlania/tlania.key" ] && [ "$(cat "$fr2/etc/ssl/tlania/tlania.key")" != "$k1" ] \
    && [ "$(openssl x509 -in "$fr2/etc/ssl/tlania/tlania.crt" -noout -pubkey)" != "$pub" ] \
    && ok "two roots: two different keys and certificates" || bad "second root: rc $rc $out"

# 2d. no se escribe nada fuera de la raíz: el openssl.cnf del sistema no cambia, nada nuevo en
#     /etc ni en el directorio de OpenSSL, y HOME (un directorio de la prueba) no recibe ningún archivo (.rnd)
cnfdir=$(openssl version -d | sed 's/^OPENSSLDIR: "\(.*\)"$/\1/')
cnfsum=$(md5sum < "$cnfdir/openssl.cnf" 2>/dev/null)
mark=$tmp/mark; touch "$mark"; mkdir -p "$tmp/home"
rm -rf "${fr2:?}/etc"; PF=$tmp/platform-fr2.conf run
[ "$rc" = 0 ] && [ "$(md5sum < "$cnfdir/openssl.cnf" 2>/dev/null)" = "$cnfsum" ] \
    && [ -z "$(find /etc "$cnfdir" -xdev -newer "$mark" -print -quit 2>/dev/null)" ] \
    && [ -z "$(ls -A "$tmp/home")" ] \
    && ok "nothing written outside the root (openssl.cnf, /etc, $cnfdir, HOME)" \
    || bad "written outside the root: rc $rc $(find /etc "$cnfdir" -xdev -newer "$mark" 2>/dev/null | head -5) $(ls -A "$tmp/home")"

# 2e. fallo de recarga: salida 3, se nombra la unidad, el par permanece
rm -rf "${fr2:?}/etc"; PF=$tmp/platform-fr2.conf run SYSTEMCTL_RC=1
[ "$rc" = 3 ] && grep -q 'apache2.service could not be reloaded' <<< "$out" && [ -f "$fr2/etc/ssl/tlania/tlania.key" ] \
    && ok "failed reload: exit 3, reported with the unit name, pair kept" || bad "failed reload: rc $rc $out"

# 2f. fallo de a2ensite: se informa, salida 3, el servidor web se recarga de todos modos
rm -rf "${fr2:?}/etc"; mkdir -p "$fr2/etc/apache2/sites-available"; : > "$fr2/etc/apache2/sites-available/tlania-ssl.conf"
PF=$tmp/platform-fr2.conf run A2ENSITE_RC=1
[ "$rc" = 3 ] && grep -q 'cannot enable the site tlania-ssl' <<< "$out" && grep -q '^systemctl reload-or-restart' <<< "$log" \
    && ok "failed a2ensite: exit 3, reported, web server still reloaded" || bad "failed a2ensite: rc $rc $out $log"

# 2g. el grupo de la llave proviene de la capa (group.tls_key)
rm -rf "${fr:?}/etc"; PF=$tmp/platform-group.conf run
grep -q "^chgrp tlskeygrp $fr/etc/ssl/tlania/.tlania-key" <<< "$log" && grep -qx 'getent group tlskeygrp' <<< "$log" \
    && ok "key group read from group.tls_key" || bad "group.tls_key: $log"

# 2b. sin archivo del sitio (tlania-framework no instalado): se crea el par, sin a2ensite
rm -rf "${fr:?}/etc"
run
[ "$rc" = 0 ] && [ -f "$key" ] && ! grep -q '^a2ensite' <<< "$log" && grep -qx "systemctl reload-or-restart apache2.service" <<< "$log" \
    && ok "no site file: pair created, nothing enabled, web server reloaded" || bad "no site file: rc $rc $log"

# 3. sin el grupo ssl-cert: falla con un mensaje, no queda ninguna llave
rm -rf "${fr:?}/etc"
run NO_SSLCERT=1
[ "$rc" != 0 ] && ok "no ssl-cert group: exit $rc" || bad "no ssl-cert group: exit 0"
grep -q 'ssl-cert' <<< "$out" && ok "no ssl-cert group: message names the group" || bad "message: $out"
[ -z "$(find "$fr" -type f 2>/dev/null)" ] && ok "no ssl-cert group: no key or certificate written" \
    || bad "files left: $(find "$fr" -type f -exec ls -l {} +)"
grep -q '^systemctl' <<< "$log" && bad "no ssl-cert group: web server restarted" || ok "no ssl-cert group: nothing restarted"

# 4. clave ausente en los datos de plataforma: salida 2 y se nombra la clave
rm -rf "${fr:?}/etc"
PF=$tmp/platform-nokey.conf run
[ "$rc" = 2 ] && grep -q "file.tls_key" <<< "$out" && ok "missing layer key: exit 2, key named" || bad "missing key: rc $rc $out"
[ -z "$(find "$fr" -type f 2>/dev/null)" ] && ! grep -q '^systemctl' <<< "$log" && ok "missing layer key: nothing written or restarted" \
    || bad "missing key: $log"

# 4b. QA-011: Apache toma como nombre del servidor el nombre completo (hostname -f, p. ej. tlania.localdomain);
#     con el nombre corto solo en el certificado avisa AH01909 en cada arranque. El certificado nombra los dos.
rm -rf "${fr:?}/etc"
run HOSTNAME_STUB=tlania FQDN_STUB=tlania.localdomain
txt=$(openssl x509 -in "$crt" -noout -text 2>/dev/null)
san=$(grep -A1 'X509v3 Subject Alternative Name' <<< "$txt" | tail -1)
grep -q 'DNS:tlania.localdomain' <<< "$san" && ok "subjectAltName names the full host name (Apache server name)" || bad "no FQDN in SAN: $san"
grep -qE 'DNS:tlania(,|$)' <<< "$san" && ok "subjectAltName keeps the short host name" || bad "no short name in SAN: $san"
grep -q 'CN *= *tlania,' <<< "$(openssl x509 -in "$crt" -noout -subject 2>/dev/null)" && ok "CN is still the short host name" \
    || bad "subject: $(openssl x509 -in "$crt" -noout -subject 2>/dev/null)"
# hostname -f falla, devuelve lo mismo, vacío o demasiado largo: solo el nombre corto, sin entradas repetidas
for f in tlania "" "$(printf 'h%.0s' $(seq 60)).x"; do
    rm -rf "${fr:?}/etc"
    run HOSTNAME_STUB=tlania FQDN_STUB="$f"
    san=$(openssl x509 -in "$crt" -noout -text 2>/dev/null | grep -A1 'X509v3 Subject Alternative Name' | tail -1)
    [ "$(tr -d ' ' <<< "$san")" = "DNS:tlania" ] && ok "full name of ${#f} characters: SAN is DNS:tlania only" || bad "full name ${#f}: SAN $san"
done
rm -rf "${fr:?}/etc"
run HOSTNAME_STUB=tlania FQDN_STUB=tlania.localdomain FQDN_RC=1
san=$(openssl x509 -in "$crt" -noout -text 2>/dev/null | grep -A1 'X509v3 Subject Alternative Name' | tail -1)
[ "$rc" = 0 ] && [ "$(tr -d ' ' <<< "$san")" = "DNS:tlania" ] && ok "hostname -f failing: SAN is DNS:tlania only" || bad "hostname -f failing: rc $rc SAN $san"

# 5. comportamiento anterior conservado: un nombre de host vacío o demasiado largo da CN=localhost.localdomain
for h in "" "$(printf 'h%.0s' $(seq 60))"; do
    rm -rf "${fr:?}/etc"
    run HOSTNAME_STUB="$h"
    openssl x509 -in "$crt" -noout -subject 2>/dev/null | grep -q 'CN *= *localhost.localdomain' \
        && ok "host name of ${#h} characters: CN=localhost.localdomain" || bad "host name ${#h}: $out"
done

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
