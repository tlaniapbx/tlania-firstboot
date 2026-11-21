#!/usr/bin/env bash
# Tlania T3.9: first boot no longer shows the Tlania Patreon dialog (with its fake
# "Erasing hard drive..." gauge when the answer was no). The script, its packaging and
# its call from tlania-admin-passwords --init are gone; --init still sets the
# language, FOP2 and SIP settings as before.
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
check "tlania-patreon script removed" "[ ! -e '$root/tlania-patreon' ]"
check "spec no longer installs tlania-patreon" "! sed '/^%changelog/,\$d' '$root/tlania-firstboot.spec' | grep -q 'tlania-patreon'"
check "--init does not call tlania-patreon" "! grep -q 'tlania-patreon' '$root/tlania-admin-passwords'"
check "--init still runs language, FOP2 and SIP steps" \
    "grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeLanguage();' && grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeSip();'"
exit $fail
