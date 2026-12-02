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
# shellcheck disable=SC2016  # check() evalúa el texto de su condición más adelante, con eval
# tlania-firstboot.service y amportal-reload.service son archivos distribuidos (antes, %post
# los escribía con heredocs y no pertenecían a ningún paquete; también existían un script SysV y un
# respaldo con chkconfig).
# Los diálogos del primer arranque deben usar la consola que les pertenece: "chvt 2" hacía que logind iniciara un getty
# en tty2 cuyo vhangup terminaba el servicio (SIGHUP) antes de que apareciera cualquier diálogo de contraseñas.
# La unidad se ejecuta solo mientras haya algo por hacer: contraseñas aún sin asignar (marcador pending)
# o install_amp diferido por el paquete tlaniaPBX (/installamp), o el paso del firewall
# pendiente (firewall-pending); ExecCondition (tlania-firstboot --needed) la omite cuando install_amp
# se abandonó tras 3 fallos, para que la unidad no se ejecute en cada arranque para siempre.
# Paquete Debian: ambas unidades se distribuyen en el .deb bajo /usr/lib/systemd/system,
# las habilita dh_installsystemd al instalar y el paquete nunca las inicia (el primer arranque
# las inicia); el paso vive en /usr/libexec/tlania-firstboot/ con generate_self_signed.sh;
# los marcadores de estado se crean en tiempo de ejecución, nunca se distribuyen.
# Paquetes: $TLANIA_DEB_DIR (exportada por .github/ci/deb13.sh). Falla, nunca omite, cuando no está definida.
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
unitf=$root/tlania-firstboot.service
reloadf=$root/amportal-reload.service
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
# shellcheck disable=SC2034  # se usa en las condiciones de check (eval)
unit=$(cat "$unitf" 2>/dev/null)

check "unit files in the repository" '[ -n "$unit" ] && [ -f "$reloadf" ]'
check "runs also for the firewall step alone" 'grep -qx "ConditionPathExists=|/var/lib/tlania-firstboot/firewall-pending" <<< "$unit"'
check "runs also for a failed spool script alone (spool-pending)" 'grep -qx "ConditionPathExists=|/var/lib/tlania-firstboot/spool-pending" <<< "$unit"'
check "skipped when nothing is due (ExecCondition --needed)" 'grep -qx "ExecCondition=/usr/libexec/tlania-firstboot/tlania-firstboot --needed" <<< "$unit"'
check "oneshot" 'grep -qx "Type=oneshot" <<< "$unit"'
check "runs the packaged script" 'grep -qx "ExecStart=/usr/libexec/tlania-firstboot/tlania-firstboot" <<< "$unit"'
check "runs while passwords are pending or install_amp is deferred" 'grep -qx "ConditionPathExists=|/var/lib/tlania-firstboot/pending" <<< "$unit" && grep -qx "ConditionPathExists=|/installamp" <<< "$unit"'
check "no chvt (no VT switch that spawns a getty on it)" '! grep -v "^#" <<< "$unit" | grep -q chvt && ! grep -v "^#" "$root/tlania-firstboot" | grep -q chvt'
check "console on tty1" 'grep -qx "StandardInput=tty" <<< "$unit" && grep -qx "TTYPath=/dev/tty1" <<< "$unit"'
check "ordered before the tty1 getty" 'grep -qx "Before=getty@tty1.service" <<< "$unit"'
check "not ordered after a getty" '! grep -q "^After=getty@" <<< "$unit"'
check "still after mariadb and asterisk" 'grep -q "^After=.*mariadb.service" <<< "$unit" && grep -q "^After=.*asterisk.service" <<< "$unit"'
check "kernel messages re-enabled even when the dialogs fail (trap)" 'grep -q "trap .*dmesg -E" "$root/tlania-firstboot" && grep -q "dmesg -D" "$root/tlania-firstboot"'
check "starts mariadb and asterisk for install_amp (Wants)" 'grep -qx "Wants=mariadb.service asterisk.service" <<< "$unit"'
check "amportal-reload runs amportal a r" 'grep -qx "ExecStart=/usr/sbin/amportal a r" "$reloadf"'
# amportal a r nunca compite con el primer arranque (contraseñas, install_amp): se ordena después de él
check "amportal-reload waits for the first boot (After=tlania-firstboot.service)" 'grep -qx "After=tlania-firstboot.service" "$reloadf"'

# los nombres de unidad siguen siendo mariadb.service / asterisk.service en Debian 13; se fijan frente a
# la capa de plataforma del checkout hermano ../tlania-config_helpers
cfg=${TLANIA_CONFIG_HELPERS:-$root/../tlania-config_helpers}
if [ -f "$cfg/platform/platform.sh" ] && [ -f "$cfg/platform/platform.d/debian13.conf" ]; then
    # shellcheck source=/dev/null
    . "$cfg/platform/platform.sh"
    lm=$(TLANIA_PLATFORM_FILE=$cfg/platform/platform.d/debian13.conf platform_unit mariadb)
    la=$(TLANIA_PLATFORM_FILE=$cfg/platform/platform.d/debian13.conf platform_unit asterisk)
    check "Wants/After name the platform units ($lm, $la)" \
        'grep -qx "Wants=$lm $la" <<< "$unit" && grep -qx "After=$lm" <<< "$unit" && grep -qx "After=$la" <<< "$unit"'
else
    echo "FAIL: the platform layer is not at $cfg/platform (clone tlania-config_helpers next to this repository)"; fail=1
fi


# --- el paquete construido (dpkg-deb, sin analizar un spec) ---
P=tlania-firstboot
if [ -z "${TLANIA_DEB_DIR:-}" ]; then
    echo "FAIL: TLANIA_DEB_DIR names the directory of the built packages"; exit 1
fi
ver=$(dpkg-parsechangelog -l "$root/debian/changelog" -S Version 2>/dev/null)
deb=$TLANIA_DEB_DIR/${P}_${ver}_all.deb
if [ -z "$ver" ] || [ ! -f "$deb" ]; then
    echo "FAIL: built package ${P}_${ver:-?}_all.deb in $TLANIA_DEB_DIR"; exit 1
fi
d=$(mktemp -d); trap 'rm -rf "$d" "${t:-}"' EXIT
dpkg-deb -c "$deb" | awk '{ print $1, $2, $6 }' | sed 's| \./| /|; s|/$||' > "$d/list"
dpkg-deb -e "$deb" "$d/ctl"
dpkg-deb -x "$deb" "$d/root"
entry() { awk -v p="$1" '$3 == p { print $1 }' "$d/list"; }
lx=/usr/libexec/tlania-firstboot
for u in tlania-firstboot.service amportal-reload.service; do
    check "$u shipped in /usr/lib/systemd/system, 0644" '[ "$(entry /usr/lib/systemd/system/$u)" = "-rw-r--r--" ]'
done
check "shipped tlania-firstboot.service is the repository unit" 'cmp -s "$d/root/usr/lib/systemd/system/tlania-firstboot.service" "$unitf"'
check "shipped amportal-reload.service is the repository unit" 'cmp -s "$d/root/usr/lib/systemd/system/amportal-reload.service" "$reloadf"'
check "first boot step at $lx/tlania-firstboot (0755)" '[ "$(entry $lx/tlania-firstboot)" = "-rwxr-xr-x" ]'
check "R9: generate_self_signed.sh at $lx/ (0755), nothing under /usr/local" \
    '[ "$(entry $lx/generate_self_signed.sh)" = "-rwxr-xr-x" ] && ! grep -q " /usr/local" "$d/list"'
check "ExecCondition/ExecStart name a file the package ships" \
    'x=$(sed -n "s|^ExecStart=||p" "$d/root/usr/lib/systemd/system/tlania-firstboot.service"); [ -x "$d/root$x" ]'
check "state markers are not shipped (pending, firewall-pending, installamp-attempts)" \
    '! grep -qE " /var/lib/tlania-firstboot/(pending|firewall-pending|installamp-attempts)$" "$d/list"'
check "state directory /var/lib/tlania-firstboot shipped, made 0700 by a statoverride in postinst (R7)" \
    '[ -n "$(entry /var/lib/tlania-firstboot)" ] && grep -q "dpkg-statoverride --update --add root root 0700 \"\$state\"" "$d/ctl/postinst"'
# dh_installsystemd: habilitada al instalar (deb-systemd-helper), nunca iniciada ni reiniciada
for u in tlania-firstboot.service amportal-reload.service; do
    check "postinst enables $u (dh_installsystemd)" 'grep -q "deb-systemd-helper enable .$u." "$d/ctl/postinst"'
done
check "postinst never starts or restarts a unit (--no-start)" '! grep -q "deb-systemd-invoke" "$d/ctl/postinst"'
check "postrm purges the enable state of both units (dh_installsystemd)" \
    'grep -q "deb-systemd-helper purge .amportal-reload.service. .tlania-firstboot.service." "$d/ctl/postrm"'

# systemd-analyze verify: ExecStart debe existir, así que se apunta a sustitutos cuando no está instalado
if command -v systemd-analyze >/dev/null 2>&1; then
    t=$(mktemp -d)
    printf '#!/bin/sh\n' > "$t/stub"; chmod +x "$t/stub"
    for u in "$unitf" "$reloadf"; do
        sed -e "s|^ExecStart=/usr/libexec/tlania-firstboot/tlania-firstboot|ExecStart=$t/stub|" \
            -e "s|^ExecCondition=/usr/libexec/tlania-firstboot/tlania-firstboot|ExecCondition=$t/stub|" \
            -e "s|^ExecStart=/usr/sbin/amportal|ExecStart=$t/stub|" "$u" > "$t/$(basename "$u")"
    done
    out=$(cd "$t" && systemd-analyze verify "$t/tlania-firstboot.service" "$t/amportal-reload.service" 2>&1)
    rel=$(printf '%s\n' "$out" | grep -E 'tlania-firstboot.service|amportal-reload.service' || true)
    check "systemd-analyze verify of both units${rel:+: $rel}" '[ -z "$rel" ]'
else
    echo "SKIP: systemd-analyze not installed"
fi
exit $fail
