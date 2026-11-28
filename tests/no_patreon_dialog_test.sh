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
# Tlania T3.9: first boot no longer shows the upstream Patreon dialog (with its fake
# "Erasing hard drive..." gauge when the answer was no). The script, its packaging and
# its call from tlania-admin-passwords --init are gone (checked in the built .deb); --init still sets the
# language, FOP2 and SIP settings as before.
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
fail=0
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fail=1; fi; }
# the script was <vendor>-patreon: match any spelling of it, before or after the rename
check "no patreon script in the repository" "! ls '$root' | grep -qi patreon"
# the built package (T17.3: the .deb, not the packaging sources): no file and no maintainer
# script names it. $TLANIA_DEB_DIR is exported by .github/ci/deb13.sh; fails when unset.
ver=$(dpkg-parsechangelog -l "$root/debian/changelog" -S Version 2>/dev/null)
deb=${TLANIA_DEB_DIR:-}/tlania-firstboot_${ver}_all.deb
if [ -n "${TLANIA_DEB_DIR:-}" ] && [ -n "$ver" ] && [ -f "$deb" ]; then
    ctl=$(mktemp -d); trap 'rm -rf "$ctl"' EXIT
    dpkg-deb -e "$deb" "$ctl"
    check "the built package ships no patreon file" "! dpkg-deb -c '$deb' | grep -qi patreon"
    check "the built package's maintainer scripts do not name a patreon script" "! cat '$ctl'/* | grep -qi patreon"
    check "the built package ships the --init helper it checks" "dpkg-deb -c '$deb' | grep -q ' ./usr/bin/tlania-admin-passwords$'"
else
    echo "FAIL: built package tlania-firstboot_${ver:-?}_all.deb in \$TLANIA_DEB_DIR (${TLANIA_DEB_DIR:-unset})"; fail=1
fi
check "--init does not call a patreon script" "! grep -qi 'patreon' '$root/tlania-admin-passwords'"
check "--init still runs language, FOP2 and SIP steps" \
    "grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeLanguage();' && grep -A12 \"^case '--init':\" '$root/tlania-admin-passwords' | grep -q 'action_changeSip();'"
exit $fail
