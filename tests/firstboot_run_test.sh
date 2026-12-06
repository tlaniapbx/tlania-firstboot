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
# El paso de primer arranque (tlania-firstboot, ejecutado por tlania-firstboot.service):
#  - las contraseñas del archivo de respuestas (propietario = la cuenta que lo ejecuta, modo 0600) van a
#    "tlania-admin-passwords --cli init" solo en el entorno, el archivo se conserva hasta que el
#    primer arranque termina (un paso fallido o interrumpido se reanuda desde él) y se elimina entonces, y ninguna
#    contraseña llega a argv ni a la salida (el journal o la consola);
#  - un archivo de respuestas inseguro se elimina sin usarlo y se ejecutan los diálogos (--init);
#  - en un primer arranque (marcador pending) el firewall del producto se activa en el mismo paso, como
#    hace Seguridad > Firewall > Activar firewall: una tabla temporal de resguardo de nftables protege mientras
#    se cargan las reglas; si firewalld.service está activo (herencia de EL, Debian no lo instala) se
#    detiene y deshabilita primero; las reglas se verifican (fwconfig --isactive); la tabla de resguardo
#    se elimina al tener éxito y en cada fallo (rechazaría toda conexión nueva en cada
#    arranque), y una carga fallida se reintenta en el siguiente arranque;
#  - los pasos se reintentan por separado: una vez asignadas las contraseñas el marcador pending cede su lugar
#    a firewall-pending, así que un arranque posterior reintenta solo el firewall (nunca los diálogos);
#  - un paso de contraseñas/instalación fallido (salida distinta de cero) conserva todos los marcadores y no toca
#    el firewall;
#  - --needed (ExecCondition de la unidad) indica si hay trabajo: un install_amp diferido
#    que ya falló 3 veces (installamp-attempts) deja de ser motivo para ejecutar;
#  - el eco de la consola se desactiva (stty -echo) mientras se ejecutan los pasos y el estado guardado se restaura
#    al salir, de modo que las teclas pulsadas entre los diálogos no se muestran en tty1;
#  - una ejecución solo para el install_amp diferido (/installamp, sin marcador pending: un
#    sistema instalado) nunca toca el firewall.
# Ejecuta el script contra comandos simulados; cualquier usuario.
set -uo pipefail
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
script=$root/tlania-firstboot
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*"; }

mkdir -p "$tmp/bin" "$tmp/lib"
# cada stub agrega "<nombre> <argv>" a $LOG
for c in sqlite3 dmesg logger; do
    printf '#!/bin/bash\necho "%s $*" >> "$LOG"\nexit 0\n' "$c" > "$tmp/bin/$c"
done
# systemctl: por omisión no hay paquete firewalld, como en Debian 13 (unidad no encontrada: sale con 4,
# como systemctl is-active para una unidad desconocida, y 5 para los demás verbos). El código de
# herencia de EL se conserva (stop_firewalld sigue existiendo), así que FIREWALLD=active (instalado y en ejecución) y
# FIREWALLD=inactive (instalado, sin ejecutar) siguen cubiertos.
cat > "$tmp/bin/systemctl" <<'EOF'
#!/bin/bash
echo "systemctl $*" >> "$LOG"
if [[ "$*" == *firewalld.service* ]]; then
    case ${FIREWALLD:-} in
        active) exit 0 ;;
        inactive) [[ "$*" == *is-active* ]] && exit 3; exit 0 ;;
        *) [[ "$*" == *is-active* ]] && exit 4; exit 5 ;;
    esac
fi
exit 0
EOF
cat > "$tmp/bin/admin-passwords" <<'EOF'
#!/bin/bash
echo "passwords $*" >> "$LOG"
echo "env maria=${TLANIA_MARIADB_PASSWORD-<unset>} admin=${TLANIA_ADMIN_PASSWORD-<unset>}" >> "$LOG"
# Imita action_installTlaniaPBX(): si install_amp termina bien, se borra /installamp; tras 3 fallos
# (installamp-attempts) ya no se ejecuta y el marcador permanece.
n=$(cat "$TLANIA_INSTALLAMP_ATTEMPTS" 2>/dev/null); [ "${PW_RC:-0}" = 0 ] && [ "${n:-0}" -lt 3 ] && rm -f "$TLANIA_INSTALLAMP_MARKER"
# SPOOL_FAIL=1: init asigna las contraseñas pero un script del spool falla (se registra spool-pending).
# --apply-spool (el reintento) borra spool-pending cuando SPOOL_RC es 0, como lo hace record_spool_result().
# SPOOL_NOMARK=1: el reintento falla y no se puede registrar spool-pending (record_spool_result
# devuelve FALSE): no se crea el marcador y la salida es 1.
if [ "${1:-}" = --apply-spool ]; then
    { [ "${SPOOL_RC:-0}" = 0 ] || [ -n "${SPOOL_NOMARK:-}" ]; } && rm -f "$TLANIA_FIRSTBOOT_SPOOL_PENDING"
    exit "${SPOOL_RC:-0}"
fi
[ "${PW_RC:-0}" = 0 ] && [ -n "${SPOOL_FAIL:-}" ] && touch "$TLANIA_FIRSTBOOT_SPOOL_PENDING"
exit "${PW_RC:-0}"
EOF
# --isactive: activo una vez que --load tuvo éxito (FW_ACTIVE_RC lo fuerza); FW_LOAD_INACTIVE: --load
# sale con 0 pero las reglas no están
cat > "$tmp/bin/fwconfig" <<'EOF'
#!/bin/bash
echo "fwconfig $*" >> "$LOG"
case $1 in
    --isactive) [ -n "${FW_ACTIVE_RC:-}" ] && exit "$FW_ACTIVE_RC"; [ -e "$FW_STATE" ]; exit ;;
    --load) rc=${FW_LOAD_RC:-0}; [ "$rc" = 0 ] && [ -z "${FW_LOAD_INACTIVE:-}" ] && touch "$FW_STATE"; exit "$rc" ;;
esac
exit 0
EOF
# fb_client (tlania-security): registra argv; FB_CLIENT_RC lo hace fallar
cat > "$tmp/bin/fb_client" <<'EOF'
#!/bin/bash
echo "fb_client $*" >> "$LOG"
[ -n "$FB_CLIENT_SLEEP" ] && sleep "$FB_CLIENT_SLEEP"
exit "${FB_CLIENT_RC:-0}"
EOF
# nft: registra argv y, para "-f -", la primera tabla del conjunto de reglas leído por stdin; NFT_RC lo hace fallar
cat > "$tmp/bin/nft" <<'EOF'
#!/bin/bash
if [ "$*" = "-f -" ]; then echo "nft -f - $(grep -o 'table inet [a-z_]* {' | head -1)" >> "$LOG"
else echo "nft $*" >> "$LOG"; fi
exit "${NFT_RC:-0}"
EOF
printf '#!/bin/bash\necho "amportal $*" >> "$LOG"\n' > "$tmp/bin/amportal"
# stty: -g imprime un estado guardado; NO_TTY=1 simula una consola que no es un terminal
printf '#!/bin/bash\n[ -n "${NO_TTY:-}" ] && exit 1\necho "stty $*" >> "$LOG"\n[ "$1" = -g ] && echo SAVED:STATE\nexit 0\n' \
    > "$tmp/bin/stty"
# runuser: registra argv y ejecuta el comando posterior a "--" (sqlite3 se ejecuta como asterisk, nunca como root)
printf '#!/bin/bash\necho "runuser $*" >> "$LOG"\nwhile [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' \
    > "$tmp/bin/runuser"
chmod +x "$tmp/bin/"*
# iptables.db existe (lo crea el paquete tlania-security); el caso 13 lo elimina
touch "$tmp/iptables.db"
# firewall-cmd: solo registra (el primer arranque ya no espera a firewalld, el caso 6 lo comprueba)
printf '#!/bin/bash\necho "firewall-cmd $*" >> "$LOG"\necho running\n' > "$tmp/bin/firewall-cmd"
chmod +x "$tmp/bin/firewall-cmd"

answers=$tmp/etc/answers; pending=$tmp/lib/pending; fwpending=$tmp/lib/firewall-pending
installamp=$tmp/installamp; attempts=$tmp/lib/installamp-attempts; spoolpending=$tmp/lib/spool-pending
mkdir -p "$tmp/etc"
run() { # [argumentos de tlania-firstboot]
    : > "$tmp/log"; rm -f "$tmp/fw-loaded"
    out=$(LOG="$tmp/log" FW_STATE="$tmp/fw-loaded" PATH="$tmp/bin:$PATH" TLANIA_FIRSTBOOT_ANSWERS="$answers" \
        TLANIA_FIRSTBOOT_PENDING="$pending" TLANIA_FIRSTBOOT_FW_PENDING="$fwpending" \
        TLANIA_FIRSTBOOT_SPOOL_PENDING="$spoolpending" TLANIA_INSTALLAMP_MARKER="$installamp" TLANIA_INSTALLAMP_ATTEMPTS="$attempts" \
        TLANIA_ADMIN_PASSWORDS="$tmp/bin/admin-passwords" \
        TLANIA_FWCONFIG="$tmp/bin/fwconfig" TLANIA_FB_CLIENT="$tmp/bin/fb_client" TLANIA_FB_CLIENT_TIMEOUT="${TLANIA_FB_CLIENT_TIMEOUT:-60}" TLANIA_IPTABLES_DB="$tmp/iptables.db" \
        TLANIA_AMPORTAL="$tmp/bin/amportal" bash "$script" "$@" 2>&1 < /dev/null)
    rc=$?
    log=$(cat "$tmp/log")
}
reset() { rm -f "$pending" "$fwpending" "$installamp" "$attempts" "$spoolpending"; }
answers_file() { # <mode>
    printf 'TLANIA_MARIADB_PASSWORD=Maria.Pw-1\r\nTLANIA_ADMIN_PASSWORD=Admin Pw_2\n' > "$answers"
    chmod "$1" "$answers"
}
line_no() { grep -n -x -F -- "$1" <<< "$log" | head -1 | cut -d: -f1; }

[ -f "$script" ] && ok "first boot script exists" || bad "no $script"

# 1. archivo de respuestas, primer arranque
reset; answers_file 600; touch "$pending"; run
[ "$rc" = 0 ] && ok "answers run exits 0" || bad "answers run rc $rc: $out"
grep -qx 'passwords --cli init' <<< "$log" && ok "tlania-admin-passwords --cli init (no password in argv)" \
    || bad "admin-passwords call: $(grep passwords <<< "$log")"
grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" && ok "passwords in the environment (CR stripped)" \
    || bad "environment: $(grep '^env' <<< "$log")"
[ ! -e "$answers" ] && ok "answers file removed" || bad "answers file left"
grep -qE 'Maria\.Pw|Admin Pw' <<< "$out" && bad "a password in the output: $out" || ok "no password in the output"
grep -v '^env ' <<< "$log" | grep -qE 'Maria\.Pw|Admin Pw' && bad "a password in some argv" || ok "no password in any argv"
grep -q 'systemctl stop firewalld\|systemctl disable firewalld' <<< "$log" \
    && bad "Debian default (no firewalld): stop/disable of a unit that does not exist: $log" \
    || ok "Debian default (no firewalld): no stop or disable attempted"
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 0' <<< "$log" \
    && ok "firewall marked active (first_time = 0)" || bad "first_time not cleared"
grep -qx 'fwconfig --load' <<< "$log" && ok "fwconfig --load" || bad "no fwconfig --load"
p=$(line_no 'passwords --cli init'); g=$(line_no 'nft -f - table inet tlania_firstboot_guard {')
l=$(line_no 'fwconfig --load'); v=$(grep -n -x 'fwconfig --isactive' <<< "$log" | tail -1 | cut -d: -f1)
x=$(line_no 'nft delete table inet tlania_firstboot_guard')
[ -n "$p" ] && [ -n "$g" ] && [ -n "$l" ] && [ -n "$v" ] && [ -n "$x" ] \
    && [ "$p" -lt "$g" ] && [ "$g" -lt "$l" ] && [ "$l" -lt "$v" ] && [ "$v" -lt "$x" ] \
    && ok "order: passwords, guard table, rules loaded and verified, guard removed" \
    || bad "order wrong:
$log"

# 1b. herencia de EL: un firewalld activo se detiene y deshabilita bajo la tabla de resguardo, antes de la carga
reset; answers_file 600; touch "$pending"; FIREWALLD=active run
grep -qx 'systemctl disable firewalld.service' <<< "$log" && ok "active firewalld disabled" || bad "firewalld not disabled"
p=$(line_no 'passwords --cli init'); g=$(line_no 'nft -f - table inet tlania_firstboot_guard {')
s=$(line_no 'systemctl stop firewalld.service'); d=$(line_no 'systemctl disable firewalld.service')
l=$(line_no 'fwconfig --load'); v=$(grep -n -x 'fwconfig --isactive' <<< "$log" | tail -1 | cut -d: -f1)
x=$(line_no 'nft delete table inet tlania_firstboot_guard')
[ -n "$p" ] && [ -n "$g" ] && [ -n "$s" ] && [ -n "$l" ] && [ -n "$v" ] && [ -n "$d" ] && [ -n "$x" ] \
    && [ "$p" -lt "$g" ] && [ "$g" -lt "$s" ] && [ "$s" -lt "$d" ] && [ "$d" -lt "$l" ] && [ "$l" -lt "$v" ] \
    && [ "$v" -lt "$x" ] \
    && ok "order: passwords, guard table, active firewalld stopped and disabled, rules loaded and verified, guard removed" \
    || bad "order wrong:
$log"
grep -q 'disable --now firewalld' <<< "$log" && bad "firewalld stopped without a guard" || ok "firewalld never stopped without the guard"
reset; answers_file 600; touch "$pending"; run
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ok "rules marked executed (exec_in_sys = 1)" || bad "exec_in_sys not set"
grep -qx 'systemctl enable tlania-firewall.service' <<< "$log" && ok "tlania-firewall enabled" || bad "tlania-firewall not enabled"
[ ! -e "$pending" ] && [ ! -e "$fwpending" ] && ok "pending markers removed after success" || bad "pending marker left"
grep -q '^dmesg -D' <<< "$log" && grep -q '^dmesg -E' <<< "$log" && ok "kernel messages off during the dialogs, back on" \
    || bad "dmesg -D/-E missing"

# las teclas pulsadas entre los diálogos no se muestran en tty1: eco desactivado antes del primer paso,
# el estado guardado de la terminal se restaura al salir
st=$(line_no 'stty -g'); off=$(line_no 'stty -echo'); p=$(line_no 'passwords --cli init')
back=$(line_no 'stty SAVED:STATE')
[ -n "$st" ] && [ -n "$off" ] && [ -n "$p" ] && [ -n "$back" ] && [ "$st" -lt "$off" ] && [ "$off" -lt "$p" ] \
    && [ "$p" -lt "$back" ] && [ "$(grep '^stty' <<< "$log" | tail -1)" = 'stty SAVED:STATE' ] \
    && ok "console echo off (stty -echo) during the steps, saved state restored on exit" || bad "stty: $log"
reset; touch "$pending"; PW_RC=1 run
grep -qx 'stty SAVED:STATE' <<< "$log" && ok "failed step: terminal state restored too" || bad "failed step: stty not restored: $log"
reset; touch "$pending"; NO_TTY=1 run
[ "$rc" = 0 ] && grep -q '^passwords' <<< "$log" && ok "no terminal (stty fails): the steps run anyway" || bad "no tty: rc $rc $log"
reset; touch "$pending"; run --needed
grep -q '^stty' <<< "$log" && bad "--needed touched the terminal" || ok "--needed does not touch the terminal"

# 2. archivo de respuestas inseguro (legible por grupo/otros): se elimina sin usarlo, se ejecutan los diálogos
reset; answers_file 644; touch "$pending"; run
[ ! -e "$answers" ] && ok "unsafe answers file removed" || bad "unsafe answers file left"
grep -qx 'passwords --init' <<< "$log" && ! grep -q 'Maria' <<< "$log" && ok "unsafe file not used: --init dialogs" \
    || bad "unsafe file used: $log"

# 3. archivo de respuestas incompleto: se elimina, se ejecutan los diálogos
reset; printf 'TLANIA_ADMIN_PASSWORD=x\n' > "$answers"; chmod 600 "$answers"; touch "$pending"; run
[ ! -e "$answers" ] && grep -qx 'passwords --init' <<< "$log" && ok "incomplete answers: removed, dialogs" \
    || bad "incomplete answers: $log"

# 4. sin archivo de respuestas: interactivo
reset; touch "$pending"; run
grep -qx 'passwords --init' <<< "$log" && ok "no answers file: --init dialogs" || bad "no answers: $log"

# 5. las contraseñas fallan: el marcador pending se conserva, el firewall no se toca
reset; touch "$pending"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ ! -e "$fwpending" ] && ok "failed passwords: rc != 0 and marker kept" \
    || bad "failed passwords: rc $rc"
grep -q 'fwconfig --load\|firewalld\|^nft' <<< "$log" && bad "firewall changed after a failed password step" \
    || ok "failed passwords: firewall untouched"

# 5b. un install_amp diferido fallido (salida distinta de cero del paso de contraseñas) conserva ambos marcadores
reset; touch "$pending" "$installamp"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ -e "$installamp" ] && [ ! -e "$fwpending" ] \
    && ! grep -q 'fwconfig --load\|firewalld' <<< "$log" && ok "failed install: markers kept, firewall untouched" \
    || bad "failed install: rc $rc $log"

# 6. firewalld presente y activo, las reglas no se cargan: firewalld permanece detenido (ya no es
#    la alternativa), se elimina la tabla de resguardo, se reinicia la bandera, solo queda el paso del firewall
#    para el siguiente arranque (contraseñas hechas), y ese reintento no ejecuta ningún paso de contraseñas
reset; touch "$pending"; FIREWALLD=active FW_LOAD_RC=1 run
grep -q 'enable --now firewalld\|start firewalld' <<< "$log" && bad "failed load: firewalld started again: $log" \
    || ok "failed load: firewalld is not started again"
grep -q '^firewall-cmd' <<< "$log" && bad "failed load: firewall-cmd polled" || ok "failed load: no firewall-cmd"
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 1' <<< "$log" \
    && ok "failed load: first_time back to 1" || bad "failed load: flag not reset"
l=$(line_no 'fwconfig --load'); x=$(line_no 'nft delete table inet tlania_firstboot_guard')
[ -n "$l" ] && [ -n "$x" ] && [ "$l" -lt "$x" ] && ok "failed load: guard table removed (never left in place)" \
    || bad "failed load: guard: $log"
grep -q 'enable tlania-firewall\|exec_in_sys = 1' <<< "$log" && bad "failed load: rules marked active: $log" \
    || ok "failed load: tlania-firewall not enabled, exec_in_sys untouched"
[ "$rc" != 0 ] && [ ! -e "$pending" ] && [ -e "$fwpending" ] && ok "failed load: rc != 0, only firewall-pending left" \
    || bad "failed load: rc $rc pending=$([ -e "$pending" ] && echo y) fw=$([ -e "$fwpending" ] && echo y)"
run
grep -q '^passwords' <<< "$log" && bad "firewall retry ran the password step: $log" || ok "firewall retry: no password step"
grep -qx 'fwconfig --load' <<< "$log" && [ "$rc" = 0 ] && [ ! -e "$fwpending" ] \
    && ok "firewall retry: rules loaded, firewall-pending removed" || bad "firewall retry: rc $rc $log"

# 6b. --load sale con 0 pero las reglas no están activas: se trata como una carga fallida
reset; touch "$pending"; FW_LOAD_INACTIVE=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" \
    && ! grep -q 'enable tlania-firewall' <<< "$log" && ok "unverified rules: failed, guard removed, retried on the next boot" \
    || bad "unverified rules: rc $rc $log"

# 6c. no se puede instalar la tabla de resguardo: firewalld no se toca en absoluto
reset; touch "$pending"; NFT_RC=1 run
grep -q '^systemctl .*firewalld\|fwconfig --load' <<< "$log" && bad "no guard: firewalld touched: $log" \
    || ok "no guard: firewalld and rules untouched"
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "no guard: firewall retried on the next boot" || bad "no guard: rc $rc"

# 6d. firewalld instalado pero sin ejecutar: se deja como está (ni se detiene ni se deshabilita), se cargan las reglas
reset; touch "$fwpending"; FIREWALLD=inactive run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && ok "inactive firewalld: firewall activated" || bad "inactive firewalld: rc $rc: $log"
grep -q 'systemctl stop firewalld\|systemctl disable firewalld' <<< "$log" && bad "inactive firewalld stopped/disabled: $log" \
    || ok "inactive firewalld: not stopped nor disabled"

# 6e. sin paquete firewalld (Debian): nada que detener, se cargan las reglas de Tlania, la tabla de resguardo desaparece
reset; touch "$fwpending"; run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && ok "no firewalld: firewall activated" || bad "no firewalld: rc $rc: $log"
grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" && ok "no firewalld: guard removed" || bad "no firewalld: guard left: $log"
grep -q 'systemctl stop firewalld\|systemctl disable firewalld' <<< "$log" && bad "no firewalld: stop/disable attempted: $log" \
    || ok "no firewalld: no stop or disable of a unit that does not exist"
grep -qx 'systemctl enable tlania-firewall.service' <<< "$log" && grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ok "no firewalld: tlania-firewall enabled, rules marked executed" || bad "no firewalld: $log"

# 6f. sin paquete firewalld y la carga falla: se elimina la tabla de resguardo (bloquearía toda conexión
#     nueva en cada arranque); se reintenta en el siguiente arranque
reset; touch "$fwpending"; FW_LOAD_RC=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "no firewalld, failed load: retried on the next boot" || bad "no firewalld, failed load: rc $rc"
grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" && ok "no firewalld, failed load: no lockout (guard removed)" \
    || bad "no firewalld, failed load: guard left: $log"

# 6g. la instalación corre sin red y el postinst de tlania-security no encuentra redes locales: el primer
#     arranque, ya con la red arriba, agrega las redes locales a las listas blancas de fail2ban
#     (fb_client localnets) antes de arrancarlo, tanto si las reglas se cargan como si fallan (SEG-005)
fb_order() { # <descripción>
    local c s
    c=$(line_no 'fb_client localnets'); s=$(line_no 'systemctl start fail2ban.service')
    [ -n "$c" ] && [ -n "$s" ] && [ "$c" -lt "$s" ] && ok "$1: fb_client localnets before fail2ban starts" \
        || bad "$1: localnets/fail2ban order:
$log"
}
reset; touch "$fwpending"; run
[ "$rc" = 0 ] && fb_order "rules loaded" || bad "rules loaded: rc $rc"
reset; touch "$fwpending"; FW_LOAD_RC=1 run
[ "$rc" != 0 ] && fb_order "failed load" || bad "failed load: rc $rc"
# fb_client falla: fail2ban arranca igual y el resultado del paso no cambia
reset; touch "$fwpending"; FB_CLIENT_RC=1 run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && grep -qx 'systemctl start fail2ban.service' <<< "$log" \
    && ok "fb_client fails: fail2ban started, firewall step done" || bad "fb_client fails: rc $rc $log"
grep -q '^logger .*fb_client localnets failed' <<< "$log" && grep -q 'fb_client localnets failed' <<< "$out" \
    && ok "fb_client fails: the failure is logged" || bad "fb_client fails: not logged: $out $log"
# fb_client se cuelga: el primer arranque no espera más que TLANIA_FB_CLIENT_TIMEOUT
reset; touch "$fwpending"; t0=$SECONDS; FB_CLIENT_SLEEP=30 TLANIA_FB_CLIENT_TIMEOUT=2 run
[ "$rc" = 0 ] && [ $((SECONDS - t0)) -lt 20 ] && grep -qx 'systemctl start fail2ban.service' <<< "$log" \
    && grep -q '^logger .*fb_client localnets failed' <<< "$log" \
    && ok "fb_client hangs: stopped by the time limit, fail2ban started" || bad "fb_client hangs: rc $rc $((SECONDS - t0))s $log"
# tlania-security sin fb_client: fail2ban arranca igual
mv "$tmp/bin/fb_client" "$tmp/fb_client.off"; reset; touch "$fwpending"; run
[ "$rc" = 0 ] && ! grep -q '^fb_client' <<< "$log" && grep -qx 'systemctl start fail2ban.service' <<< "$log" \
    && ok "no fb_client: fail2ban started" || bad "no fb_client: rc $rc $log"
mv "$tmp/fb_client.off" "$tmp/bin/fb_client"

# 7. firewall ya activo: no se recarga
reset; touch "$pending"; FW_ACTIVE_RC=0 run
grep -q 'fwconfig --load\|firewalld' <<< "$log" && bad "active firewall reloaded" || ok "active firewall left alone"

# 8. sistema instalado, solo el install_amp diferido (sin marcador pending): el firewall no se toca
reset; touch "$installamp"; run
grep -qx 'passwords --init' <<< "$log" && ok "deferred install_amp run: --init (runs install_amp)" || bad "no --init: $log"
grep -q 'fwconfig\|firewalld' <<< "$log" && bad "installed system: firewall touched" || ok "installed system: firewall untouched"

# 9. --needed (ExecCondition): 0 = hay trabajo, 1 = nada (la unidad se omite)
reset; run --needed; [ "$rc" = 1 ] && ok "--needed: nothing pending -> 1" || bad "--needed idle rc $rc"
for m in "$pending" "$fwpending" "$installamp"; do
    reset; touch "$m"; run --needed
    [ "$rc" = 0 ] && ok "--needed: $(basename "$m") -> 0" || bad "--needed $(basename "$m") rc $rc"
done
reset; touch "$installamp"; echo 2 > "$attempts"; run --needed
[ "$rc" = 0 ] && ok "--needed: install_amp failed twice -> retried" || bad "--needed 2 attempts rc $rc"
echo 3 > "$attempts"; run --needed
[ "$rc" = 1 ] && grep -q '^logger .*not retried at boot' <<< "$log" && [ -e "$installamp" ] \
    && ok "--needed: install_amp failed 3 times -> 1, logged to the journal, marker kept" \
    || bad "--needed 3 attempts rc $rc: $log"
grep -q '^passwords\|^fwconfig\|^systemctl' <<< "$log" && bad "--needed ran a step: $log" || ok "--needed runs no step"
touch "$pending"; run --needed
[ "$rc" = 0 ] && ok "--needed: passwords still pending after an abandoned install -> 0" || bad "rc $rc"

# 11. el archivo de respuestas dirige todo el primer arranque: se conserva (mismo contenido, 0600) hasta que el
#     primer arranque termina (todos los marcadores borrados), de modo que un paso fallido o interrumpido se reanuda
#     sin supervisión con las mismas respuestas en el siguiente arranque; luego se elimina. Nunca se
#     imprime ningún secreto.
answers_intact() { [ -f "$answers" ] && [ "$(stat -c %a "$answers")" = 600 ] \
    && [ "$(cat "$answers")" = "$(printf 'TLANIA_MARIADB_PASSWORD=Maria.Pw-1\r\nTLANIA_ADMIN_PASSWORD=Admin Pw_2')" ]; }
no_secret_out() { ! grep -qE 'Maria\.Pw|Admin Pw' <<< "$out"; }
# 11a. paso de contraseñas/instalación fallido (install_amp falló): se conserva, y el reintento lo usa
reset; answers_file 600; touch "$pending" "$installamp"; PW_RC=1 run
[ "$rc" != 0 ] && answers_intact && no_secret_out && ok "failed install step: answers file kept (0600, unchanged)" \
    || bad "failed install step: answers file lost or changed (rc $rc): $out"
run
grep -qx 'passwords --cli init' <<< "$log" && grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" \
    && ok "retry after a failed install step: same answers, no dialogs" || bad "retry: $log"
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && [ ! -e "$answers" ] && no_secret_out \
    && ok "first boot completed: markers cleared, answers file removed" || bad "completion: rc $rc $out"
# 11b. corte de energía a mitad del paso de contraseñas/instalación (el proceso se termina a la fuerza)
cat > "$tmp/bin/admin-passwords-killed" <<'EOF'
#!/bin/bash
echo "passwords $*" >> "$LOG"
kill -9 $PPID
sleep 5
EOF
chmod +x "$tmp/bin/admin-passwords-killed"
reset; answers_file 600; touch "$pending" "$installamp"
out=$(LOG="$tmp/log" PATH="$tmp/bin:$PATH" TLANIA_FIRSTBOOT_ANSWERS="$answers" \
    TLANIA_FIRSTBOOT_PENDING="$pending" TLANIA_FIRSTBOOT_FW_PENDING="$fwpending" \
    TLANIA_INSTALLAMP_MARKER="$installamp" TLANIA_INSTALLAMP_ATTEMPTS="$attempts" \
    TLANIA_ADMIN_PASSWORDS="$tmp/bin/admin-passwords-killed" TLANIA_FWCONFIG="$tmp/bin/fwconfig" \
    TLANIA_IPTABLES_DB="$tmp/iptables.db" TLANIA_AMPORTAL="$tmp/bin/amportal" bash "$script" 2>&1 < /dev/null)
answers_intact && [ -e "$pending" ] && ok "killed mid install step: answers file and marker kept" \
    || bad "killed mid install step: answers file lost"
run
grep -qx 'passwords --cli init' <<< "$log" && [ "$rc" = 0 ] && [ ! -e "$answers" ] \
    && ok "next boot after the power loss: resumed from the answers, completed, file removed" \
    || bad "resume after power loss: rc $rc $log"
# 11c. contraseñas asignadas, el firewall falló: se conserva hasta que el paso del firewall tenga éxito
reset; answers_file 600; touch "$pending"; FW_LOAD_RC=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && answers_intact && ok "firewall step failed: answers file kept" \
    || bad "firewall failed: answers lost (rc $rc)"
run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && [ ! -e "$answers" ] && ok "firewall retried and done: answers file removed" \
    || bad "firewall retry: rc $rc answers=$([ -e "$answers" ] && echo kept)"
# 11d. install_amp abandonado (3 fallos, no se reintenta en el arranque) y el resto hecho: nada en el arranque
#      volverá a leer el archivo, así que no permanece en disco
reset; answers_file 600; touch "$pending" "$installamp"; echo 3 > "$attempts"; run
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && [ -e "$installamp" ] && [ ! -e "$answers" ] \
    && ok "abandoned install_amp, rest done: answers file removed, /installamp kept" \
    || bad "abandoned install_amp: rc $rc answers=$([ -e "$answers" ] && echo kept)"
# 11e. un install_amp diferido aún pendiente conserva el archivo aunque las contraseñas y el firewall estén hechos
reset; answers_file 600; touch "$installamp"; echo 1 > "$attempts"; PW_RC=1 run
answers_intact && ok "install_amp still due: answers file kept" || bad "install_amp due: answers lost"

# 11f. tlania-admin-passwords --cli init asignó la contraseña de root de MariaDB pero falló un paso posterior (la
#      contraseña del administrador web): salida distinta de cero. pending y el archivo de respuestas permanecen, el siguiente
#      arranque ejecuta --cli init de nuevo con las mismas respuestas (tlania-admin-passwords se reanuda desde su
#      estado de pasos, /var/lib/tlania-firstboot/init-steps, y completa la contraseña web), y
#      solo entonces se elimina el archivo
reset; answers_file 600; touch "$pending"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ ! -e "$fwpending" ] && answers_intact && no_secret_out \
    && ok "web password step failed: pending and answers file (0600, unchanged) kept" \
    || bad "web password step failed: rc $rc pending=$([ -e "$pending" ] && echo y) answers=$([ -e "$answers" ] && echo y)"
run
grep -qx 'passwords --cli init' <<< "$log" && grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" \
    && ! grep -q 'passwords --init' <<< "$log" && [ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$answers" ] \
    && ok "next boot: --cli init with the same answers (no dialog), completed, answers file removed" \
    || bad "resume after the web password failure: rc $rc $log"

# 12. un script del spool falló durante el paso de contraseñas (spool-pending): las contraseñas y el
#     firewall están hechos (no se vuelven a pedir), la ejecución falla y lo indica en la consola, y
#     el siguiente arranque reintenta solo el spool (tlania-admin-passwords --apply-spool)
reset; answers_file 600; touch "$pending"; SPOOL_FAIL=1 run
[ "$rc" != 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && [ -e "$spoolpending" ] \
    && ok "spool failed: run fails, passwords and firewall done, spool-pending kept" \
    || bad "spool failed: rc $rc pending=$([ -e "$pending" ] && echo y) fw=$([ -e "$fwpending" ] && echo y) spool=$([ -e "$spoolpending" ] && echo y)"
grep -q 'fwconfig --load' <<< "$log" && ok "spool failed: the firewall is still activated" || bad "spool failed: no firewall: $log"
grep -qx 'passwords --apply-spool' <<< "$log" && bad "spool failed: retried in the same pass: $log" \
    || ok "spool failed: not retried in the same pass"
grep -q 'database scripts.*next boot' <<< "$out" && grep -q '^logger .*database scripts' <<< "$log" \
    && ok "spool failed: console and journal say the next boot retries" || bad "spool failed: no message: $out"
[ ! -e "$answers" ] && ok "spool failed: answers file removed (the retry needs no password)" \
    || bad "spool failed: answers file kept"
run --needed; [ "$rc" = 0 ] && ok "--needed: spool-pending -> 0" || bad "--needed spool-pending rc $rc"
SPOOL_RC=1 run
grep -qx 'passwords --apply-spool' <<< "$log" && ! grep -q 'passwords --init\|passwords --cli' <<< "$log" \
    && ! grep -q 'fwconfig' <<< "$log" && ok "spool retry: only --apply-spool, no dialogs, firewall untouched" \
    || bad "spool retry: $log"
[ "$rc" != 0 ] && [ -e "$spoolpending" ] && grep -q 'database scripts.*next boot' <<< "$out" \
    && ok "spool retry failed: rc != 0, spool-pending kept, reported" || bad "spool retry failed: rc $rc $out"
run
[ "$rc" = 0 ] && [ ! -e "$spoolpending" ] && grep -qx 'passwords --apply-spool' <<< "$log" \
    && ok "spool retry succeeded: spool-pending cleared, rc 0" || bad "spool retry ok: rc $rc $log"
run --needed; [ "$rc" = 1 ] && ok "--needed: nothing left after the spool retry -> 1" || bad "--needed after spool rc $rc"
# 12b. el reintento del spool falló y no se pudo registrar spool-pending (sin
#      marcador, --apply-spool sale con 1): la ejecución sigue fallando y lo indica en la consola y en el journal
reset; touch "$spoolpending"; SPOOL_RC=1 SPOOL_NOMARK=1 run
grep -qx 'passwords --apply-spool' <<< "$log" && [ ! -e "$spoolpending" ] && [ "$rc" != 0 ] \
    && ok "spool retry failed without a marker: rc != 0" || bad "spool retry without a marker: rc $rc $log"
grep -q 'database scripts failed.*could not be recorded' <<< "$out" \
    && grep -q '^logger .*database scripts failed.*could not be recorded' <<< "$log" \
    && ok "spool retry failed without a marker: console and journal say so" \
    || bad "spool retry without a marker: no message: $out"

# 13. las banderas del firewall se escriben con sqlite3 como asterisk, nunca como root
reset; touch "$fwpending"; run
grep -qx 'runuser -u asterisk -- sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 0' <<< "$log" \
    && grep -qx 'runuser -u asterisk -- sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ! grep -q '^runuser' <<< "$(grep -v 'runuser -u asterisk -- sqlite3 ' <<< "$log")" \
    && [ "$(grep -c '^sqlite3 ' <<< "$log")" = "$(grep -c '^runuser -u asterisk -- sqlite3 ' <<< "$log")" ] \
    && ok "sqlite3 runs as asterisk (runuser -u asterisk --)" || bad "sqlite3 not run as asterisk: $log"

# 13a. falta iptables.db: sqlite3 nunca lo crea (tendría propietario root), el firewall se
#      deja sin cambios (sin tabla de resguardo ni carga) y el paso se reintenta en el siguiente arranque
rm -f "$tmp/iptables.db"
reset; touch "$fwpending"; run
[ ! -e "$tmp/iptables.db" ] && ! grep -q 'sqlite3' <<< "$log" && ok "missing iptables.db: sqlite3 not run, not created" \
    || bad "missing iptables.db: $log"
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ! grep -q '^nft\|fwconfig --load\|enable tlania-firewall' <<< "$log" \
    && grep -q 'iptables.db is missing' <<< "$out" \
    && ok "missing iptables.db: firewall unchanged, retried on the next boot, reported" || bad "missing iptables.db: rc $rc $out $log"

# 13b. iptables.db es un enlace simbólico: no se sigue
ln -s "$tmp/elsewhere.db" "$tmp/iptables.db"; touch "$tmp/elsewhere.db"
reset; touch "$fwpending"; run
! grep -q 'sqlite3' <<< "$log" && [ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "symlinked iptables.db: sqlite3 not run" \
    || bad "symlinked iptables.db: rc $rc $log"
rm -f "$tmp/iptables.db" "$tmp/elsewhere.db"; touch "$tmp/iptables.db"

# 10. tlania-security no instalado: solo contraseñas
reset; touch "$pending"; rm -f "$tmp/bin/fwconfig"; run
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && ok "without tlania-security: passwords only, done" \
    || bad "without fwconfig: rc $rc"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
