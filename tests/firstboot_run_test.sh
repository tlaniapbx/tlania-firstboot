#!/usr/bin/env bash
# The first boot step (issabel-firstboot, run by issabel-firstboot.service):
#  - passwords from the answers file (owner = the account running it, mode 0600) go to
#    "issabel-admin-passwords --cli init" in the environment only, the file is read once and
#    removed, and no password reaches argv or the output (the journal or the console);
#  - an unsafe answers file is removed unused and the dialogs (--init) run instead;
#  - on a first boot (pending marker) the product firewall replaces firewalld in the same
#    step, as Security > Firewall > Activate FireWall does; if loading fails, firewalld comes
#    back so the system is never left without a firewall;
#  - a run only for the deferred install_amp (/installamp, no pending marker: an installed
#    system) never touches the firewall.
# Runs the script against stub commands; any user.
set -uo pipefail
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
script=$root/issabel-firstboot
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*"; }

mkdir -p "$tmp/bin" "$tmp/lib"
# every stub appends "<name> <argv>" to $LOG
for c in systemctl sqlite3 dmesg; do
    printf '#!/bin/bash\necho "%s $*" >> "$LOG"\nexit 0\n' "$c" > "$tmp/bin/$c"
done
cat > "$tmp/bin/admin-passwords" <<'EOF'
#!/bin/bash
echo "passwords $*" >> "$LOG"
echo "env maria=${ISSABEL_MARIADB_PASSWORD-<unset>} admin=${ISSABEL_ADMIN_PASSWORD-<unset>}" >> "$LOG"
exit "${PW_RC:-0}"
EOF
cat > "$tmp/bin/fwconfig" <<'EOF'
#!/bin/bash
echo "fwconfig $*" >> "$LOG"
case $1 in --isactive) exit "${FW_ACTIVE_RC:-1}" ;; --load) exit "${FW_LOAD_RC:-0}" ;; esac
exit 0
EOF
printf '#!/bin/bash\necho "amportal $*" >> "$LOG"\n' > "$tmp/bin/amportal"
chmod +x "$tmp/bin/"*

answers=$tmp/etc/answers; pending=$tmp/lib/pending
mkdir -p "$tmp/etc"
run() {
    : > "$tmp/log"
    out=$(LOG="$tmp/log" PATH="$tmp/bin:$PATH" ISSABEL_FIRSTBOOT_ANSWERS="$answers" \
        ISSABEL_FIRSTBOOT_PENDING="$pending" ISSABEL_ADMIN_PASSWORDS="$tmp/bin/admin-passwords" \
        ISSABEL_FWCONFIG="$tmp/bin/fwconfig" ISSABEL_IPTABLES_DB="$tmp/iptables.db" \
        ISSABEL_AMPORTAL="$tmp/bin/amportal" bash "$script" 2>&1 < /dev/null)
    rc=$?
    log=$(cat "$tmp/log")
}
answers_file() { # <mode>
    printf 'ISSABEL_MARIADB_PASSWORD=Maria.Pw-1\r\nISSABEL_ADMIN_PASSWORD=Admin Pw_2\n' > "$answers"
    chmod "$1" "$answers"
}
line_no() { grep -n -F -- "$1" <<< "$log" | head -1 | cut -d: -f1; }

[ -f "$script" ] && ok "first boot script exists" || bad "no $script"

# 1. answers file, first boot
answers_file 600; touch "$pending"; run
[ "$rc" = 0 ] && ok "answers run exits 0" || bad "answers run rc $rc: $out"
grep -qx 'passwords --cli init' <<< "$log" && ok "issabel-admin-passwords --cli init (no password in argv)" \
    || bad "admin-passwords call: $(grep passwords <<< "$log")"
grep -qx 'env maria=Maria.Pw-1 admin=Admin Pw_2' <<< "$log" && ok "passwords in the environment (CR stripped)" \
    || bad "environment: $(grep '^env' <<< "$log")"
[ ! -e "$answers" ] && ok "answers file removed" || bad "answers file left"
grep -qE 'Maria\.Pw|Admin Pw' <<< "$out" && bad "a password in the output: $out" || ok "no password in the output"
grep -v '^env ' <<< "$log" | grep -qE 'Maria\.Pw|Admin Pw' && bad "a password in some argv" || ok "no password in any argv"
grep -qx 'systemctl disable --now firewalld.service' <<< "$log" && ok "firewalld disabled" || bad "firewalld not disabled"
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 0' <<< "$log" \
    && ok "firewall marked active (first_time = 0)" || bad "first_time not cleared"
grep -qx 'fwconfig --load' <<< "$log" && ok "fwconfig --load" || bad "no fwconfig --load"
a=$(line_no 'systemctl disable --now firewalld.service'); b=$(line_no 'fwconfig --load'); p=$(line_no 'passwords --cli init')
[ -n "$a" ] && [ -n "$b" ] && [ -n "$p" ] && [ "$p" -lt "$a" ] && [ "$a" -lt "$b" ] \
    && ok "order: passwords, firewalld off, nftables firewall load" || bad "order wrong:\n$log"
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET exec_in_sys = 1' <<< "$log" \
    && ok "rules marked executed (exec_in_sys = 1)" || bad "exec_in_sys not set"
grep -qx 'systemctl enable issabel-firewall.service' <<< "$log" && ok "issabel-firewall enabled" || bad "issabel-firewall not enabled"
[ ! -e "$pending" ] && ok "pending marker removed after success" || bad "pending marker left"
grep -q '^dmesg -D' <<< "$log" && grep -q '^dmesg -E' <<< "$log" && ok "kernel messages off during the dialogs, back on" \
    || bad "dmesg -D/-E missing"

# 2. unsafe answers file (group/other readable): removed unused, dialogs instead
answers_file 644; touch "$pending"; run
[ ! -e "$answers" ] && ok "unsafe answers file removed" || bad "unsafe answers file left"
grep -qx 'passwords --init' <<< "$log" && ! grep -q 'Maria' <<< "$log" && ok "unsafe file not used: --init dialogs" \
    || bad "unsafe file used: $log"

# 3. incomplete answers file: removed, dialogs
printf 'ISSABEL_ADMIN_PASSWORD=x\n' > "$answers"; chmod 600 "$answers"; touch "$pending"; run
[ ! -e "$answers" ] && grep -qx 'passwords --init' <<< "$log" && ok "incomplete answers: removed, dialogs" \
    || bad "incomplete answers: $log"

# 4. no answers file: interactive
touch "$pending"; run
grep -qx 'passwords --init' <<< "$log" && ok "no answers file: --init dialogs" || bad "no answers: $log"

# 5. passwords fail: pending marker kept, firewall untouched
touch "$pending"; PW_RC=1 run
[ "$rc" != 0 ] && [ -e "$pending" ] && ok "failed passwords: rc != 0 and marker kept" || bad "failed passwords: rc $rc"
grep -q 'fwconfig --load\|firewalld' <<< "$log" && bad "firewall changed after a failed password step" \
    || ok "failed passwords: firewall untouched"

# 6. firewall load fails: firewalld back, flag reset, marker kept (retried next boot)
touch "$pending"; FW_LOAD_RC=1 run
grep -qx 'systemctl enable --now firewalld.service' <<< "$log" && ok "failed load: firewalld enabled again" \
    || bad "failed load: firewalld not restored"
grep -qx 'sqlite3 '"$tmp"'/iptables.db UPDATE tmp_execute SET first_time = 1' <<< "$log" \
    && ok "failed load: first_time back to 1" || bad "failed load: flag not reset"
[ "$rc" != 0 ] && [ -e "$pending" ] && ok "failed load: rc != 0, marker kept" || bad "failed load: rc $rc"

# 7. firewall already active: not reloaded
touch "$pending"; FW_ACTIVE_RC=0 run
grep -q 'fwconfig --load\|firewalld' <<< "$log" && bad "active firewall reloaded" || ok "active firewall left alone"

# 8. installed system, only the deferred install_amp (no pending marker): firewall untouched
rm -f "$pending"; run
grep -qx 'passwords --init' <<< "$log" && ok "deferred install_amp run: --init (runs install_amp)" || bad "no --init: $log"
grep -q 'fwconfig\|firewalld' <<< "$log" && bad "installed system: firewall touched" || ok "installed system: firewall untouched"

# 9. issabel-security not installed: passwords only
touch "$pending"; rm -f "$tmp/bin/fwconfig"; run
[ "$rc" = 0 ] && [ ! -e "$pending" ] && ok "without issabel-security: passwords only, done" || bad "without fwconfig: rc $rc"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
