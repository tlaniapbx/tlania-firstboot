#!/usr/bin/env bash
# Tlania T3.9: first boot no longer shows the upstream Patreon dialog (with its fake
# "Erasing hard drive..." gauge when the answer was no). The script, its packaging and
# its call from tlania-admin-passwords --init are gone; --init still sets the
# language, FOP2 and SIP settings as before.
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
# the script was <vendor>-patreon: match any spelling of it, before or after the rename
check "no patreon script in the repository" "! ls '$root' | grep -qi patreon"
check "the Debian package does not install a patreon script" "! cat '$root'/debian/*.install '$root/debian/rules' | grep -qi 'patreon'"
check "--init does not call a patreon script" "! grep -qi 'patreon' '$root/tlania-admin-passwords'"
check "--init still runs language, FOP2 and SIP steps" \
    "grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeLanguage();' && grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeSip();'"
exit $fail
