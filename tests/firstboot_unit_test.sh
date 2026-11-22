#!/usr/bin/env bash
# tlania-firstboot.service and amportal-reload.service are shipped files (before, %post
# wrote them with heredocs and they belonged to no package; a SysV script and a chkconfig
# fallback existed too).
# The first boot dialogs must use the console they own: "chvt 2" made logind start a getty
# on tty2 whose vhangup killed the service (SIGHUP) before any password dialog appeared.
# The unit runs only while there is something to do: passwords not set yet (pending marker)
# or install_amp deferred by the tlaniaPBX package (/installamp), or the firewall step left
# over (firewall-pending); ExecCondition (tlania-firstboot --needed) skips it once install_amp
# was abandoned after 3 failures, so the unit does not run on every boot forever.
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
spec=$root/tlania-firstboot.spec
unitf=$root/tlania-firstboot.service
reloadf=$root/amportal-reload.service
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
unit=$(cat "$unitf" 2>/dev/null)
body=$(sed '/^%changelog/,$d' "$spec")
files=$(sed -n '/^%files$/,/^%changelog$/p' "$spec")

check "unit file shipped" '[ -n "$unit" ] && [ -f "$reloadf" ]'
check "no unit heredoc in the spec" '! grep -qE "<<.[A-Z]*FIRSTBOOT|<<.AMPORTALRELOAD|cat > /usr/lib/systemd" <<< "$body"'
check "no SysV script, chkconfig or init.d in the spec" '! grep -v "^[[:space:]]*#" <<< "$body" | grep -qE "chkconfig|init\.d|/var/lock/subsys"'
check "units in %files" 'grep -q "^%attr(0644, root, root) %{_prefix}/lib/systemd/system/tlania-firstboot.service$" <<< "$files" && grep -q "^%attr(0644, root, root) %{_prefix}/lib/systemd/system/amportal-reload.service$" <<< "$files"'
check "first boot script in %files (0755)" 'grep -q "^%attr(0755, root, root) %{_libexecdir}/tlania-firstboot$" <<< "$files"'
check "pending marker owned (%ghost)" 'grep -q "^%ghost /var/lib/tlania-firstboot/pending$" <<< "$files"'
check "firewall-pending and installamp-attempts owned (%ghost)" 'grep -q "^%ghost /var/lib/tlania-firstboot/firewall-pending$" <<< "$files" && grep -q "^%ghost /var/lib/tlania-firstboot/installamp-attempts$" <<< "$files"'
check "runs also for the firewall step alone" 'grep -qx "ConditionPathExists=|/var/lib/tlania-firstboot/firewall-pending" <<< "$unit"'
check "skipped when nothing is due (ExecCondition --needed)" 'grep -qx "ExecCondition=/usr/libexec/tlania-firstboot --needed" <<< "$unit"'
check "oneshot" 'grep -qx "Type=oneshot" <<< "$unit"'
check "runs the packaged script" 'grep -qx "ExecStart=/usr/libexec/tlania-firstboot" <<< "$unit"'
check "runs while passwords are pending or install_amp is deferred" 'grep -qx "ConditionPathExists=|/var/lib/tlania-firstboot/pending" <<< "$unit" && grep -qx "ConditionPathExists=|/installamp" <<< "$unit"'
check "no chvt (no VT switch that spawns a getty on it)" '! grep -v "^#" <<< "$unit" | grep -q chvt && ! grep -v "^#" "$root/tlania-firstboot" | grep -q chvt'
check "console on tty1" 'grep -qx "StandardInput=tty" <<< "$unit" && grep -qx "TTYPath=/dev/tty1" <<< "$unit"'
check "ordered before the tty1 getty" 'grep -qx "Before=getty@tty1.service" <<< "$unit"'
check "not ordered after a getty" '! grep -q "^After=getty@" <<< "$unit"'
check "still after mariadb and asterisk" 'grep -q "^After=.*mariadb.service" <<< "$unit" && grep -q "^After=.*asterisk.service" <<< "$unit"'
check "kernel messages re-enabled even when the dialogs fail (trap)" 'grep -q "trap .*dmesg -E" "$root/tlania-firstboot" && grep -q "dmesg -D" "$root/tlania-firstboot"'
check "starts mariadb and asterisk for install_amp (Wants)" 'grep -qx "Wants=mariadb.service asterisk.service" <<< "$unit"'
check "amportal-reload runs amportal a r" 'grep -qx "ExecStart=/usr/sbin/amportal a r" "$reloadf"'

# T14.3b: the unit names stay mariadb.service / asterisk.service on Debian 13; pinned against
# the platform layer of the sibling checkout ../tlania-config_helpers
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

# systemd-analyze verify: ExecStart must exist, so point it at stand-ins when not installed
if command -v systemd-analyze >/dev/null 2>&1; then
    t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
    printf '#!/bin/sh\n' > "$t/stub"; chmod +x "$t/stub"
    for u in "$unitf" "$reloadf"; do
        sed -e "s|^ExecStart=/usr/libexec/tlania-firstboot|ExecStart=$t/stub|" \
            -e "s|^ExecCondition=/usr/libexec/tlania-firstboot|ExecCondition=$t/stub|" \
            -e "s|^ExecStart=/usr/sbin/amportal|ExecStart=$t/stub|" "$u" > "$t/$(basename "$u")"
    done
    out=$(cd "$t" && systemd-analyze verify "$t/tlania-firstboot.service" "$t/amportal-reload.service" 2>&1)
    rel=$(printf '%s\n' "$out" | grep -E 'tlania-firstboot.service|amportal-reload.service' || true)
    check "systemd-analyze verify of both units${rel:+: $rel}" '[ -z "$rel" ]'
else
    echo "SKIP: systemd-analyze not installed"
fi
exit $fail
