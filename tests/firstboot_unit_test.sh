#!/usr/bin/env bash
# issabel-firstboot.service must show its dialogs on the console it owns:
# "chvt 2" made logind start a getty on tty2, whose vhangup killed the
# service with SIGHUP within a second (the password dialogs never showed).
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
unit=$(sed -n "/<<'ISSABELFIRSTBOOT'/,/^ISSABELFIRSTBOOT$/p" "$root/issabel-firstboot.spec")
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
check "unit found in the spec" '[ -n "$unit" ]'
check "no chvt (no VT switch that spawns a getty on it)" '! grep -v "^#" <<< "$unit" | grep -q chvt'
check "runs on tty1" 'grep -qx "TTYPath=/dev/tty1" <<< "$unit"'
check "ordered before the tty1 getty" 'grep -qx "Before=getty@tty1.service" <<< "$unit"'
check "not ordered after a getty" '! grep -q "^After=getty@" <<< "$unit"'
check "still after mariadb and asterisk" 'grep -q "^After=.*mariadb.service" <<< "$unit" && grep -q "^After=.*asterisk.service" <<< "$unit"'
check "kernel messages re-enabled even when the dialogs fail" 'grep -q "dmesg -E" <<< "$unit" && ! grep -q "&& dmesg -E" <<< "$unit"'
exit $fail
