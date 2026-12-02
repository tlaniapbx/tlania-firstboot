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
# .deb construido de tlania-firstboot: campos de control, contenido,
# modos y scripts del mantenedor, leídos con dpkg-deb desde el propio paquete (sin analizar un spec).
# El comportamiento instalado (marcador pending, /etc/tlania.conf, SQL de compatibilidad, remove/purge) está en
# tests/deb_lifecycle_test.sh (root).
# Paquetes: $TLANIA_DEB_DIR (exportada por .github/ci/deb13.sh). Falla, nunca omite, cuando no está definida.
set -u
top=$(cd "$(dirname "$0")/.." && pwd)
pass=0; fail=0
ok()  { pass=$((pass + 1)); echo "PASS: $*"; }
bad() { fail=$((fail + 1)); echo "FAIL: $*"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
finish() { echo "tests: pass=$pass fail=$fail"; [ "$fail" -eq 0 ]; exit $?; }

P=tlania-firstboot
[ -n "${TLANIA_DEB_DIR:-}" ] || { bad "TLANIA_DEB_DIR names the directory of the built packages"; finish; }
ver=$(dpkg-parsechangelog -l "$top/debian/changelog" -S Version 2>/dev/null)
deb=$TLANIA_DEB_DIR/${P}_${ver}_all.deb
[ -n "$ver" ] && [ -f "$deb" ] || { bad "built package ${P}_${ver:-?}_all.deb in $TLANIA_DEB_DIR"; finish; }
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
dpkg-deb -c "$deb" | awk '{ print $1, $2, $6 }' | sed 's| \./| /|; s|/$||' > "$T/list"
dpkg-deb -e "$deb" "$T/ctl"
dpkg-deb -x "$deb" "$T/root"
has()   { awk '{ print $3 }' "$T/list" | grep -qx "$1"; }
mode()  { awk -v p="$1" '$3 == p { print $1 }' "$T/list"; }
field() { dpkg-deb -f "$deb" "$1"; }
dep=$(field Depends)
depends() { tr ',' '\n' <<< "$dep" | grep -qE "^ *$1( |\$)"; }

# campos de control
check "version continues the RPM line (5.0.0-9 -> 5.0.0.10 or later)" 'dpkg --compare-versions "$ver" ge 5.0.0.10'
check "changelog distribution trixie" '[ "$(dpkg-parsechangelog -l "$top/debian/changelog" -S Distribution)" = trixie ]'
check "source format 3.0 (native)" '[ "$(cat "$top/debian/source/format")" = "3.0 (native)" ]'
check "Architecture: all" '[ "$(field Architecture)" = all ]'
check "Section: admin" '[ "$(field Section)" = admin ]'
for p in mariadb-server mariadb-client dialog cracklib-runtime sqlite3 kbd sasl2-bin ssl-cert \
         openssl php-cli php-pear php8.4-cli php8.4-mysql php8.4-sqlite3; do
    check "Depends names $p" 'depends "$p"'
done
check "Depends: tlania-config-helpers (>= 5.0.0.10) (platform layer, D42)" \
    'tr "," "\n" <<< "$dep" | grep -qE "^ *tlania-config-helpers \(>= 5\.0\.0\.10\)"'
check "no dependency on tlania-framework (D42: firstboot works without it)" '! depends tlania-framework'
check "R3: no Provides/Replaces/Breaks/Conflicts" '[ -z "$(for f in Provides Replaces Breaks Conflicts; do field $f; done)" ]'
check "R3: no relation names issabel or elastix" '! { field Depends; field Recommends; field Suggests; } | grep -qiE "issabel|elastix"'

# contenido
check "R9: nothing under /usr/local, /tftpboot or /etc/init.d" '! awk "{print \$3}" "$T/list" | grep -qE "^/(usr/local|tftpboot|etc/init\.d)(/|$)"'
check "R7: every entry root:root in the archive" '! awk "\$2 != \"root/root\"" "$T/list" | grep -q .'
check "no world-writable file" '! awk "\$1 ~ /^-.......w/" "$T/list" | grep -q .'
for f in /usr/bin/tlania-admin-passwords /usr/bin/change-passwords \
         /usr/libexec/tlania-firstboot/tlania-firstboot /usr/libexec/tlania-firstboot/generate_self_signed.sh; do
    check "$f shipped 0755" '[ "$(mode "$f")" = "-rwxr-xr-x" ]'
done
for m in tlania-admin-passwords change-passwords; do
    check "manual page of $m shipped" 'has "/usr/share/man/man8/$m.8.gz"'
done
# shellcheck disable=SC2034  # se usa en las condiciones de check (eval)
sql=/usr/share/tlania-firstboot/compat-dbscripts/02-asteriskuser-password.sql
check "compat SQL shipped 0644 and identical to the repository copy" \
    '[ "$(mode $sql)" = "-rw-r--r--" ] && cmp -s "$T/root$sql" "$top/compat-dbscripts/02-asteriskuser-password.sql"'
check "spool /var/spool/tlania-mysqldbscripts shipped (0755)" '[ "$(mode /var/spool/tlania-mysqldbscripts)" = "drwxr-xr-x" ]'
check "/etc/tlania.conf is not a package file (it holds credentials other packages read)" '! has /etc/tlania.conf && ! grep -qs tlania.conf "$T/ctl/conffiles"'
check "tlania-admin-passwords calls generate_self_signed.sh from /usr/libexec/tlania-firstboot (R9)" \
    'grep -q "/usr/libexec/tlania-firstboot/generate_self_signed.sh" "$T/root/usr/bin/tlania-admin-passwords" && ! grep -q "/usr/local/sbin/generate_self_signed" "$T/root/usr/bin/tlania-admin-passwords"'
check "copyright in DEP-5 with GPL-3.0-or-later (R10)" \
    'grep -qx "Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/" "$T/root/usr/share/doc/$P/copyright" && grep -qx "License: GPL-3.0-or-later" "$T/root/usr/share/doc/$P/copyright"'

# scripts del mantenedor; "own" = la parte escrita a mano, sin comentarios y
# sin las secciones que agrega debhelper
own() { sed '/^# Automatically added by/,/^# End automatically added section/d; /^[[:space:]]*#/d' "$T/ctl/$1"; }
for s in postinst prerm postrm; do
    [ -f "$T/ctl/$s" ] || continue
    check "$s: shellcheck -s sh clean" 'shellcheck -s sh "$T/ctl/$s" >/dev/null'
    check "$s: set -e and #!/bin/sh" '[ "$(head -1 "$T/ctl/$s")" = "#!/bin/sh" ] && grep -qx "set -e" "$T/ctl/$s"'
    check "$s: never runs the menu/DB tools (R5)" '! own "$s" | grep -qE "tlania-(menumerge|menuremove|dbprocess)|installer\.php"'
    check "$s: no hand-written systemctl (R8)" '! own "$s" | grep -qw systemctl'
    check "$s: unknown argument fails" 'grep -q "called with unknown argument" "$T/ctl/$s"'
done
# reglas de seguridad de root para los scripts del mantenedor
check "L34 rule 2: no maintainer script passes a MariaDB password in argv" \
    '! cat "$T/ctl/postinst" "$T/ctl/postrm" | grep -v "^[[:space:]]*#" | grep -qE "(mysql|mariadb)[^|;]* (-p|--password)"'
check "L34 rule 3: no lock file in /run/lock" '! grep -rq "/run/lock" "$T/ctl" "$T/root"'
check "L34 rule 4: no conffile (nothing a helper edits is a dpkg conffile)" '[ ! -s "$T/ctl/conffiles" ]'
check "L34 rule 1: postinst queues into the spool only when it is root-owned, and replaces the target" \
    'grep -q "stat -c %u \"\$spool\"" "$T/ctl/postinst" && grep -q "rm -f \"\$spool/" "$T/ctl/postinst"'
check "F5: postinst queues the compat SQL only while the first boot is pending" \
    'grep -B1 "queue_compat_sql$" "$T/ctl/postinst" | grep -q "\$state/pending"'
check "postinst handles configure, triggered and abort-*" \
    'grep -q "configure)" "$T/ctl/postinst" && grep -qE "abort-upgrade\|abort-remove\|abort-deconfigure\|triggered" "$T/ctl/postinst"'
check "postinst: drop of the implicit root@'%' at the end of configure, non-fatal" \
    'grep -q "tlania-admin-passwords --drop-implicit-remote-root" "$T/ctl/postinst" && grep -A3 "tlania-admin-passwords --drop-implicit-remote-root" "$T/ctl/postinst" | grep -qE "\|\||then"'
# el archivo se nombra una sola vez (conf=/etc/tlania.conf); solo ">>" puede escribir en él
check "postinst never removes, moves, edits or truncates /etc/tlania.conf (only appends)" \
    'code=$(grep -v "^[[:space:]]*#" "$T/ctl/postinst"); grep -q "^ *conf=/etc/tlania.conf$" <<< "$code" && ! grep -qE "\<(rm|mv|sed|truncate|cp)\>.*\\\$conf|(^|[^>])> *\"?\\\$conf" <<< "$code"'
check "postrm: all cases, purge removes /var/lib/tlania-firstboot" \
    'grep -q "remove|upgrade|failed-upgrade|abort-install|abort-upgrade|disappear" "$T/ctl/postrm" && grep -q "rm -rf /var/lib/tlania-firstboot" "$T/ctl/postrm"'
check "postrm: purge removes the answers file (plaintext passwords)" \
    'sed -n "/^ *purge)/,/;;/p" "$T/ctl/postrm" | grep -q "rm -f /etc/tlania-firstboot.answers"'
check "postrm never removes /etc/tlania.conf" '! grep -v "^[[:space:]]*#" "$T/ctl/postrm" | grep -q "/etc/tlania.conf"'
check "postrm: spool removed only when empty (rmdir)" \
    'grep -q "rmdir /var/spool/tlania-mysqldbscripts" "$T/ctl/postrm" && ! grep -q "rm -rf /var/spool" "$T/ctl/postrm"'
finish
