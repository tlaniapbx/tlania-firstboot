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
# The first boot step (tlania-firstboot, run by tlania-firstboot.service):
#  - passwords from the answers file (owner = the account running it, mode 0600) go to
#    "tlania-admin-passwords --cli init" in the environment only, the file is kept until the
#    first boot completes (a failed or killed step resumes from it) and removed then, and no
#    password reaches argv or the output (the journal or the console);
#  - an unsafe answers file is removed unused and the dialogs (--init) run instead;
#  - on a first boot (pending marker) the product firewall is activated in the same step, as
#    Security > Firewall > Activate FireWall does: a temporary nftables guard table holds while
#    the rules load; if firewalld.service is active (EL heritage, not installed by Debian) it is
#    stopped and disabled first; the rules are verified (fwconfig --isactive); the guard table
#    is removed on success and on every failure (it would refuse every new connection on every
#    boot), and a failed load is retried on the next boot (T14.6);
#  - the steps are retried separately: once the passwords are set the pending marker gives way
#    to firewall-pending, so a later boot retries only the firewall (never the dialogs);
#  - a failed password/install step (non-zero exit) keeps every marker and leaves the firewall
#    alone;
#  - --needed (ExecCondition of the unit) says whether there is work: a deferred install_amp
#    that already failed 3 times (installamp-attempts) is no longer a reason to run;
#  - console echo is off (stty -echo) while the steps run and the saved state comes back on
#    exit, so keys typed between the dialogs do not show on tty1 (F3);
#  - a run only for the deferred install_amp (/installamp, no pending marker: an installed
#    system) never touches the firewall.
# Runs the script against stub commands; any user.
set -uo pipefail
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
script=$root/tlania-firstboot
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*"; }

mkdir -p "$tmp/bin" "$tmp/lib"
# every stub appends "<name> <argv>" to $LOG
for c in sqlite3 dmesg logger; do
    printf '#!/bin/bash\necho "%s $*" >> "$LOG"\nexit 0\n' "$c" > "$tmp/bin/$c"
done
# systemctl: by default there is no firewalld package, as on Debian 13 (unit not found: exit 4
# as systemctl is-active gives for an unknown unit, 5 for the other verbs). The EL heritage
# code stays (T14.6 kept stop_firewalld), so FIREWALLD=active (installed and running) and
# FIREWALLD=inactive (installed, not running) remain covered.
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
# as action_installTlaniaPBX(): a successful install_amp removes /installamp; after 3 failures
# (installamp-attempts) it is not run and the marker stays
n=$(cat "$TLANIA_INSTALLAMP_ATTEMPTS" 2>/dev/null); [ "${PW_RC:-0}" = 0 ] && [ "${n:-0}" -lt 3 ] && rm -f "$TLANIA_INSTALLAMP_MARKER"
# SPOOL_FAIL=1: init sets the passwords but a spool script fails (spool-pending recorded);
# --apply-spool (the retry) clears spool-pending when SPOOL_RC is 0, as record_spool_result()
# SPOOL_NOMARK=1: the retry fails and spool-pending cannot be recorded (record_spool_result
# returns FALSE): no marker, exit 1
if [ "${1:-}" = --apply-spool ]; then
    { [ "${SPOOL_RC:-0}" = 0 ] || [ -n "${SPOOL_NOMARK:-}" ]; } && rm -f "$TLANIA_FIRSTBOOT_SPOOL_PENDING"
    exit "${SPOOL_RC:-0}"
fi
[ "${PW_RC:-0}" = 0 ] && [ -n "${SPOOL_FAIL:-}" ] && touch "$TLANIA_FIRSTBOOT_SPOOL_PENDING"
exit "${PW_RC:-0}"
EOF
# --isactive: active once --load succeeded (FW_ACTIVE_RC forces it); FW_LOAD_INACTIVE: --load
# exits 0 but the rules are not there
cat > "$tmp/bin/fwconfig" <<'EOF'
#!/bin/bash
echo "fwconfig $*" >> "$LOG"
case $1 in
    --isactive) [ -n "${FW_ACTIVE_RC:-}" ] && exit "$FW_ACTIVE_RC"; [ -e "$FW_STATE" ]; exit ;;
    --load) rc=${FW_LOAD_RC:-0}; [ "$rc" = 0 ] && [ -z "${FW_LOAD_INACTIVE:-}" ] && touch "$FW_STATE"; exit "$rc" ;;
esac
exit 0
EOF
# nft: logs argv, and for "-f -" the first table of the ruleset read on stdin; NFT_RC fails it
cat > "$tmp/bin/nft" <<'EOF'
#!/bin/bash
if [ "$*" = "-f -" ]; then echo "nft -f - $(grep -o 'table inet [a-z_]* {' | head -1)" >> "$LOG"
else echo "nft $*" >> "$LOG"; fi
exit "${NFT_RC:-0}"
EOF
printf '#!/bin/bash\necho "amportal $*" >> "$LOG"\n' > "$tmp/bin/amportal"
# stty: -g prints a saved state; NO_TTY=1 simulates a console that is not a terminal
printf '#!/bin/bash\n[ -n "${NO_TTY:-}" ] && exit 1\necho "stty $*" >> "$LOG"\n[ "$1" = -g ] && echo SAVED:STATE\nexit 0\n' \
    > "$tmp/bin/stty"
# runuser: logs argv and runs the command after "--" (sqlite3 runs as asterisk, never as root)
printf '#!/bin/bash\necho "runuser $*" >> "$LOG"\nwhile [ "$#" -gt 0 ] && [ "$1" != -- ]; do shift; done\nshift\nexec "$@"\n' \
    > "$tmp/bin/runuser"
chmod +x "$tmp/bin/"*
# iptables.db exists (the tlania-security package creates it); case 13 removes it
touch "$tmp/iptables.db"
# firewall-cmd: only logs (the first boot no longer waits for firewalld, case 6 asserts it)
printf '#!/bin/bash\necho "firewall-cmd $*" >> "$LOG"\necho running\n' > "$tmp/bin/firewall-cmd"
chmod +x "$tmp/bin/firewall-cmd"

answers=$tmp/etc/answers; pending=$tmp/lib/pending; fwpending=$tmp/lib/firewall-pending
installamp=$tmp/installamp; attempts=$tmp/lib/installamp-attempts; spoolpending=$tmp/lib/spool-pending
mkdir -p "$tmp/etc"
run() { # [arguments of tlania-firstboot]
    : > "$tmp/log"; rm -f "$tmp/fw-loaded"
    out=$(LOG="$tmp/log" FW_STATE="$tmp/fw-loaded" PATH="$tmp/bin:$PATH" TLANIA_FIRSTBOOT_ANSWERS="$answers" \
        TLANIA_FIRSTBOOT_PENDING="$pending" TLANIA_FIRSTBOOT_FW_PENDING="$fwpending" \
        TLANIA_FIRSTBOOT_SPOOL_PENDING="$spoolpending" TLANIA_INSTALLAMP_MARKER="$installamp" TLANIA_INSTALLAMP_ATTEMPTS="$attempts" \
        TLANIA_ADMIN_PASSWORDS="$tmp/bin/admin-passwords" \
        TLANIA_FWCONFIG="$tmp/bin/fwconfig" TLANIA_IPTABLES_DB="$tmp/iptables.db" \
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

# 1. answers file, first boot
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

# 1b. EL heritage: an active firewalld is stopped and disabled under the guard, before the load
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

# F3: keys typed between the dialogs are not echoed on tty1: echo off before the first step,
# the saved terminal state back on exit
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

# 2. unsafe answers file (group/other readable): removed unused, dialogs instead
reset; answers_file 644; touch "$pending"; run
[ ! -e "$answers" ] && ok "unsafe answers file removed" || bad "unsafe answers file left"
grep -qx 'passwords --init' <<< "$log" && ! grep -q 'Maria' <<< "$log" && ok "unsafe file not used: --init dialogs" \
    || bad "unsafe file used: $log"

# 3. incomplete answers file: removed, dialogs
reset; printf 'TLANIA_ADMIN_PASSWORD=x\n' > "$answers"; chmod 600 "$answers"; touch "$pending"; run
[ ! -e "$answers" ] && grep -qx 'passwords --init' <<< "$log" && ok "incomplete answers: removed, dialogs" \
    || bad "incomplete answers: $log"

# 4. no answers file: interactive
reset; touch "$pending"; run
grep -qx 'passwords --init' <<< "$log" && ok "no answers file: --init dialogs" || bad "no answers: $log"

# 5. passwords fail: pending marker kept, firewall untouched
reset; touch "$pending"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ ! -e "$fwpending" ] && ok "failed passwords: rc != 0 and marker kept" \
    || bad "failed passwords: rc $rc"
grep -q 'fwconfig --load\|firewalld\|^nft' <<< "$log" && bad "firewall changed after a failed password step" \
    || ok "failed passwords: firewall untouched"

# 5b. a failed deferred install_amp (non-zero exit of the password step) keeps both markers
reset; touch "$pending" "$installamp"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ -e "$installamp" ] && [ ! -e "$fwpending" ] \
    && ! grep -q 'fwconfig --load\|firewalld' <<< "$log" && ok "failed install: markers kept, firewall untouched" \
    || bad "failed install: rc $rc $log"

# 6. firewalld present and active, the rules fail to load: firewalld stays stopped (it is not
#    the fallback any more), the guard is removed, flag reset, only the firewall step is left
#    for the next boot (passwords done), and that retry runs no password step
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

# 6b. --load exits 0 but the rules are not active: handled as a failed load
reset; touch "$pending"; FW_LOAD_INACTIVE=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" \
    && ! grep -q 'enable tlania-firewall' <<< "$log" && ok "unverified rules: failed, guard removed, retried on the next boot" \
    || bad "unverified rules: rc $rc $log"

# 6c. the guard cannot be installed: firewalld is not touched at all
reset; touch "$pending"; NFT_RC=1 run
grep -q '^systemctl .*firewalld\|fwconfig --load' <<< "$log" && bad "no guard: firewalld touched: $log" \
    || ok "no guard: firewalld and rules untouched"
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "no guard: firewall retried on the next boot" || bad "no guard: rc $rc"

# 6d. firewalld installed but not running: left alone (not stopped, not disabled), rules loaded
reset; touch "$fwpending"; FIREWALLD=inactive run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && ok "inactive firewalld: firewall activated" || bad "inactive firewalld: rc $rc: $log"
grep -q 'systemctl stop firewalld\|systemctl disable firewalld' <<< "$log" && bad "inactive firewalld stopped/disabled: $log" \
    || ok "inactive firewalld: not stopped nor disabled"

# 6e. no firewalld package (Debian): nothing to stop, the Tlania rules load, the guard goes away
reset; touch "$fwpending"; run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && ok "no firewalld: firewall activated" || bad "no firewalld: rc $rc: $log"
grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" && ok "no firewalld: guard removed" || bad "no firewalld: guard left: $log"
grep -q 'systemctl stop firewalld\|systemctl disable firewalld' <<< "$log" && bad "no firewalld: stop/disable attempted: $log" \
    || ok "no firewalld: no stop or disable of a unit that does not exist"
grep -qx 'systemctl enable tlania-firewall.service' <<< "$log" && grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ok "no firewalld: tlania-firewall enabled, rules marked executed" || bad "no firewalld: $log"

# 6f. no firewalld package and the load fails: the guard is removed (it would block every new
#     connection on every boot); retried on the next boot
reset; touch "$fwpending"; FW_LOAD_RC=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "no firewalld, failed load: retried on the next boot" || bad "no firewalld, failed load: rc $rc"
grep -qx 'nft delete table inet tlania_firstboot_guard' <<< "$log" && ok "no firewalld, failed load: no lockout (guard removed)" \
    || bad "no firewalld, failed load: guard left: $log"

# 7. firewall already active: not reloaded
reset; touch "$pending"; FW_ACTIVE_RC=0 run
grep -q 'fwconfig --load\|firewalld' <<< "$log" && bad "active firewall reloaded" || ok "active firewall left alone"

# 8. installed system, only the deferred install_amp (no pending marker): firewall untouched
reset; touch "$installamp"; run
grep -qx 'passwords --init' <<< "$log" && ok "deferred install_amp run: --init (runs install_amp)" || bad "no --init: $log"
grep -q 'fwconfig\|firewalld' <<< "$log" && bad "installed system: firewall touched" || ok "installed system: firewall untouched"

# 9. --needed (ExecCondition): 0 = work to do, 1 = nothing (the unit is skipped)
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

# 11. the answers file drives the whole first boot: it is kept (same content, 0600) until the
#     first boot completes (every marker cleared), so a failed or interrupted step resumes
#     unattended from the same answers on the next boot; then it is removed. No secret is
#     ever printed.
answers_intact() { [ -f "$answers" ] && [ "$(stat -c %a "$answers")" = 600 ] \
    && [ "$(cat "$answers")" = "$(printf 'TLANIA_MARIADB_PASSWORD=Maria.Pw-1\r\nTLANIA_ADMIN_PASSWORD=Admin Pw_2')" ]; }
no_secret_out() { ! grep -qE 'Maria\.Pw|Admin Pw' <<< "$out"; }
# 11a. failed password/install step (install_amp failed): kept, then the retry uses it
reset; answers_file 600; touch "$pending" "$installamp"; PW_RC=1 run
[ "$rc" != 0 ] && answers_intact && no_secret_out && ok "failed install step: answers file kept (0600, unchanged)" \
    || bad "failed install step: answers file lost or changed (rc $rc): $out"
run
grep -qx 'passwords --cli init' <<< "$log" && grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" \
    && ok "retry after a failed install step: same answers, no dialogs" || bad "retry: $log"
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && [ ! -e "$answers" ] && no_secret_out \
    && ok "first boot completed: markers cleared, answers file removed" || bad "completion: rc $rc $out"
# 11b. power loss in the middle of the password/install step (the process is killed)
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
# 11c. passwords set, firewall failed: kept until the firewall step succeeds
reset; answers_file 600; touch "$pending"; FW_LOAD_RC=1 run
[ "$rc" != 0 ] && [ -e "$fwpending" ] && answers_intact && ok "firewall step failed: answers file kept" \
    || bad "firewall failed: answers lost (rc $rc)"
run
[ "$rc" = 0 ] && [ ! -e "$fwpending" ] && [ ! -e "$answers" ] && ok "firewall retried and done: answers file removed" \
    || bad "firewall retry: rc $rc answers=$([ -e "$answers" ] && echo kept)"
# 11d. install_amp abandoned (3 failures, not retried at boot) and the rest done: nothing at boot
#      will read the file again, so it does not stay on disk
reset; answers_file 600; touch "$pending" "$installamp"; echo 3 > "$attempts"; run
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && [ -e "$installamp" ] && [ ! -e "$answers" ] \
    && ok "abandoned install_amp, rest done: answers file removed, /installamp kept" \
    || bad "abandoned install_amp: rc $rc answers=$([ -e "$answers" ] && echo kept)"
# 11e. a deferred install_amp still due keeps the file even though passwords and firewall are done
reset; answers_file 600; touch "$installamp"; echo 1 > "$attempts"; PW_RC=1 run
answers_intact && ok "install_amp still due: answers file kept" || bad "install_amp due: answers lost"

# 11f. tlania-admin-passwords --cli init set the MariaDB root password but a later step (the
#      web admin password) failed: non-zero exit. pending and the answers file stay, the next
#      boot runs --cli init again with the same answers (tlania-admin-passwords resumes from its
#      step state, /var/lib/tlania-firstboot/init-steps, and completes the web password), and
#      only then the file is removed
reset; answers_file 600; touch "$pending"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && [ ! -e "$fwpending" ] && answers_intact && no_secret_out \
    && ok "web password step failed: pending and answers file (0600, unchanged) kept" \
    || bad "web password step failed: rc $rc pending=$([ -e "$pending" ] && echo y) answers=$([ -e "$answers" ] && echo y)"
run
grep -qx 'passwords --cli init' <<< "$log" && grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" \
    && ! grep -q 'passwords --init' <<< "$log" && [ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$answers" ] \
    && ok "next boot: --cli init with the same answers (no dialog), completed, answers file removed" \
    || bad "resume after the web password failure: rc $rc $log"

# 12. a spool script failed during the password step (spool-pending): the passwords and the
#     firewall are done (never asked again), the run fails and says so on the console, and
#     the next boot retries only the spool (tlania-admin-passwords --apply-spool)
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
# 12b. the spool retry failed and spool-pending could not be recorded (verifier probe: no
#      marker, --apply-spool exit 1): the run still fails and says so on the console and journal
reset; touch "$spoolpending"; SPOOL_RC=1 SPOOL_NOMARK=1 run
grep -qx 'passwords --apply-spool' <<< "$log" && [ ! -e "$spoolpending" ] && [ "$rc" != 0 ] \
    && ok "spool retry failed without a marker: rc != 0" || bad "spool retry without a marker: rc $rc $log"
grep -q 'database scripts failed.*could not be recorded' <<< "$out" \
    && grep -q '^logger .*database scripts failed.*could not be recorded' <<< "$log" \
    && ok "spool retry failed without a marker: console and journal say so" \
    || bad "spool retry without a marker: no message: $out"

# 13. the firewall flags are written with sqlite3 as asterisk, never as root
reset; touch "$fwpending"; run
grep -qx 'runuser -u asterisk -- sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 0' <<< "$log" \
    && grep -qx 'runuser -u asterisk -- sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ! grep -q '^runuser' <<< "$(grep -v 'runuser -u asterisk -- sqlite3 ' <<< "$log")" \
    && [ "$(grep -c '^sqlite3 ' <<< "$log")" = "$(grep -c '^runuser -u asterisk -- sqlite3 ' <<< "$log")" ] \
    && ok "sqlite3 runs as asterisk (runuser -u asterisk --)" || bad "sqlite3 not run as asterisk: $log"

# 13a. iptables.db missing: never created by sqlite3 (it would be root-owned), the firewall is
#      left unchanged (no guard, no load) and the step is retried on the next boot
rm -f "$tmp/iptables.db"
reset; touch "$fwpending"; run
[ ! -e "$tmp/iptables.db" ] && ! grep -q 'sqlite3' <<< "$log" && ok "missing iptables.db: sqlite3 not run, not created" \
    || bad "missing iptables.db: $log"
[ "$rc" != 0 ] && [ -e "$fwpending" ] && ! grep -q '^nft\|fwconfig --load\|enable tlania-firewall' <<< "$log" \
    && grep -q 'iptables.db is missing' <<< "$out" \
    && ok "missing iptables.db: firewall unchanged, retried on the next boot, reported" || bad "missing iptables.db: rc $rc $out $log"

# 13b. iptables.db is a symlink: not followed
ln -s "$tmp/elsewhere.db" "$tmp/iptables.db"; touch "$tmp/elsewhere.db"
reset; touch "$fwpending"; run
! grep -q 'sqlite3' <<< "$log" && [ "$rc" != 0 ] && [ -e "$fwpending" ] && ok "symlinked iptables.db: sqlite3 not run" \
    || bad "symlinked iptables.db: rc $rc $log"
rm -f "$tmp/iptables.db" "$tmp/elsewhere.db"; touch "$tmp/iptables.db"

# 10. tlania-security not installed: passwords only
reset; touch "$pending"; rm -f "$tmp/bin/fwconfig"; run
[ "$rc" = 0 ] && [ ! -e "$pending" ] && [ ! -e "$fwpending" ] && ok "without tlania-security: passwords only, done" \
    || bad "without fwconfig: rc $rc"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
