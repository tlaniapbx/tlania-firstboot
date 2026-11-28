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
# Every program the first boot runs is installed by the package (T17.3; EL10 finding: the RPM
# ran openssl without requiring it). The commands are extracted from the three scripts:
#  - tlania-firstboot, generate_self_signed.sh: every simple command of the shell syntax tree
#    (shfmt --to-json; heredoc bodies and strings are not commands) and the program after the
#    "--" of runuser, plus the absolute paths
#    the scripts default to (TLANIA_*:-/usr/sbin/amportal);
#  - tlania-admin-passwords: the PHP tokens of system(), exec(), passthru(), popen(),
#    shell_exec() and proc_open() (not methods such as PDO's $db->exec()): first word of every
#    command and of every pipeline part, quoted arguments left out;
#  - the interpreters of the #! lines;
#  - and always the commands the specification names (openssl, dialog, cracklib-check,
#    saslpasswd2, sqlite3, nft, mariadb, php, logger, stty, tlania-change-language,
#    tlania-change-sip, amportal), each of which must still be used by one of the scripts.
# Each command resolves on PATH (/usr/sbin:/usr/bin:/sbin:/bin) and its real file through
# dpkg -S to a package that is in Depends of the built .deb or is Essential. A command with no
# owner fails the test. The only exceptions are listed in DEPLOYED below: programs that the
# first boot runs only on a system where another Tlania package put them (install_amp deploys
# amportal; tlania-security ships fwconfig; tlania-framework brings apache2's a2ensite with
# its site); their package must be in Depends or Recommends of the built .deb.
# Packages: $TLANIA_DEB_DIR (exported by .github/ci/deb13.sh). Fails, never skips, when unset.
# Needs dpkg, shfmt, jq and php (.github/ci/deps).
set -uo pipefail
root=${1:-$(cd "$(dirname "$0")/.." && pwd)}
P=tlania-firstboot
pass=0; fail=0
ok()  { pass=$((pass+1)); echo "PASS $*"; }
bad() { fail=$((fail+1)); echo "FAIL $*"; }

for t in dpkg dpkg-deb shfmt jq php; do
    command -v "$t" >/dev/null || { echo "FAIL $t is needed by this test (.github/ci/deps)"; exit 1; }
done
if [ -z "${TLANIA_DEB_DIR:-}" ]; then
    echo "FAIL TLANIA_DEB_DIR names the directory of the built packages"; exit 1
fi
ver=$(dpkg-parsechangelog -l "$root/debian/changelog" -S Version 2>/dev/null)
deb=$TLANIA_DEB_DIR/${P}_${ver}_all.deb
[ -n "$ver" ] && [ -f "$deb" ] || { echo "FAIL built package ${P}_${ver:-?}_all.deb in $TLANIA_DEB_DIR"; exit 1; }

# package names of a relationship field, alternatives included, versions and arch removed
field_pkgs() { dpkg-deb -f "$deb" "$1" | tr ',|' '\n\n' | sed 's/[[:space:]]*(.*//; s/:.*//; s/^[[:space:]]*//; s/[[:space:]]*$//' | grep -v '^$'; }
depends=$(field_pkgs Depends)
recommends=$(field_pkgs Recommends)
in_list() { grep -qxF -- "$1" <<< "$2"; }

# <command> <package> <reason>: not owned by any package on a system without that package
DEPLOYED="amportal tlaniapbx install_amp deploys /usr/sbin/amportal (the first boot calls it after install_amp)
retrieve_conf tlaniapbx install_amp deploys AMPBIN (/var/lib/asterisk/bin)
module_admin tlaniapbx install_amp deploys AMPBIN (/var/lib/asterisk/bin)
install_amp tlaniapbx /usr/src/tlaniaPBX/framework/install_amp, run only while tlaniapbx left /installamp
sip2pjsip tlaniapbx /usr/libexec/tlaniapbx, run after install_amp only when present
post-install-amp tlaniapbx /usr/libexec/tlaniapbx, run after install_amp only when present
asterisk tlania-asterisk the PBX engine install_amp configures
fwconfig tlania-security the firewall step runs only when tlania-security is installed
a2ensite tlania-framework apache2 (a dependency of tlania-framework); run only when its tlania-ssl site file exists
create_fop2_manager_user.pl - FOP2 is not packaged: run only when /usr/local/fop2 exists"
deployed_pkg() { awk -v c="$1" '$1 == c { print $2 }' <<< "$DEPLOYED"; }

# --- extraction ---
shell_cmds() { # file
    local f=$1 funcs
    funcs=$(shfmt --to-json < "$f" | jq -r '.. | objects | select(.Type == "FuncDecl") | .Name.Value')
    shfmt --to-json < "$f" | jq -r '.. | objects | select(.Type == "CallExpr") | .Args[0].Parts[0]
        | select(.Type == "Lit") | .Value' \
        | grep -vxF -f <(printf '%s\n' $funcs) | grep -v '^platform_'
    # the program runuser runs as another user (runuser -u asterisk -- sqlite3 ...)
    shfmt --to-json < "$f" | jq -r '.. | objects | select(.Type == "CallExpr")
        | [(.Args // [])[] | (.Parts // [])[0] | select(. != null and .Type == "Lit") | .Value] as $a
        | select($a[0] == "runuser") | ($a | index("--")) as $i | select($i != null) | $a[$i + 1] // empty'
    # absolute program paths a variable defaults to
    grep -oE ':-/[A-Za-z0-9_./+-]+\}' "$f" | sed 's/^:-//; s/}$//' \
        | grep -E '/(s?bin|libexec|privileged|framework)/' || true
}
php_cmds() { # file
    php -r '
        $t = token_get_all(file_get_contents($argv[1]));
        $calls = array("system", "exec", "passthru", "popen", "shell_exec", "proc_open");
        // command lines built in a variable first ($passwordCheck = "echo ... | cracklib-check")
        $vars = array();
        for ($i = 0; $i < count($t); $i++) {
            if (!is_array($t[$i]) || $t[$i][0] !== T_VARIABLE) continue;
            $j = $i + 1; while (is_array($t[$j] ?? null) && $t[$j][0] === T_WHITESPACE) $j++;
            if (($t[$j] ?? null) !== "=") continue;
            // only a plain string expression: literals, variables, "." and double quotes
            $text = ""; $plain = TRUE;
            for ($j++; $j < count($t) && $t[$j] !== ";"; $j++) {
                if (is_array($t[$j]) && $t[$j][0] === T_CONSTANT_ENCAPSED_STRING) $text .= substr($t[$j][1], 1, -1);
                elseif (is_array($t[$j]) && $t[$j][0] === T_ENCAPSED_AND_WHITESPACE) $text .= $t[$j][1];
                elseif (is_array($t[$j]) && $t[$j][0] === T_VARIABLE) $text .= " \$ARG ";
                elseif (is_array($t[$j]) && $t[$j][0] === T_WHITESPACE) continue;
                elseif ($t[$j] === "." || $t[$j] === chr(34) || $t[$j] === "[" || $t[$j] === "]") continue;
                elseif (is_array($t[$j]) && in_array($t[$j][0], array(T_LNUMBER, T_NUM_STRING))) continue;
                else { $plain = FALSE; break; }
            }
            if ($plain && $text !== "") $vars[$t[$i][1]] = $text;
        }
        for ($i = 0; $i < count($t); $i++) {
            if (!is_array($t[$i]) || $t[$i][0] !== T_STRING || !in_array(strtolower($t[$i][1]), $calls)) continue;
            // a declaration or a method ($db->exec(), PDO SQL) is not a program call
            $k = $i - 1; while ($k > 0 && is_array($t[$k]) && $t[$k][0] === T_WHITESPACE) $k--;
            if (is_array($t[$k]) && in_array($t[$k][0], array(T_FUNCTION, T_OBJECT_OPERATOR, T_DOUBLE_COLON,
                defined("T_NULLSAFE_OBJECT_OPERATOR") ? T_NULLSAFE_OBJECT_OPERATOR : -1))) continue;
            $depth = 0; $text = ""; $first = TRUE;
            for ($j = $i + 1; $j < count($t); $j++) {
                $v = is_array($t[$j]) ? $t[$j][1] : $t[$j];
                if ($v === "(") { $depth++; continue; }
                if ($v === ")") { if (--$depth === 0) break; continue; }
                if ($depth === 1 && $v === ",") { $text .= "\n"; continue; }
                if (is_array($t[$j]) && $t[$j][0] === T_CONSTANT_ENCAPSED_STRING) $text .= substr($v, 1, -1);
                elseif (is_array($t[$j]) && $t[$j][0] === T_ENCAPSED_AND_WHITESPACE) $text .= $v;
                elseif (is_array($t[$j]) && $t[$j][0] === T_VARIABLE) $text .= ($text === "" && isset($vars[$t[$j][1]])) ? $vars[$t[$j][1]] : " \$ARG ";
                elseif ($v === "\"") $text .= " ";
            }
            // first argument only (the command); proc_open(array(...)) keeps its first element
            $arg = strtok($text, "\n");
            // quoted arguments of the command (sed "s|a|b|", -rx "manager reload") are not pipelines
            $q = chr(34); $sq = chr(39); $arg = str_replace(chr(92).$q, $q, (string)$arg);
            $arg = preg_replace("/".$q."[^".$q."]*".$q."|".$sq."[^".$sq."]*".$sq."/", " ", $arg);
            foreach (preg_split("/\\|\\||&&|[|;]/", (string)$arg) as $part) {
                $w = strtok(trim($part), " ");
                if ($w !== FALSE && preg_match("#^[A-Za-z0-9_./+-]+$#", $w) && $w[0] !== "-") echo $w, "\n";
            }
        }' "$1"
}
interp() { sed -n '1s/^#![[:space:]]*\([^[:space:]]*\).*/\1/p' "$1"; }

scripts="$root/tlania-firstboot $root/generate_self_signed.sh $root/tlania-admin-passwords"
cmds=$( {
    shell_cmds "$root/tlania-firstboot"
    shell_cmds "$root/generate_self_signed.sh"
    php_cmds "$root/tlania-admin-passwords"
    for f in $scripts; do interp "$f"; done
} | sort -u)

# the extraction sees what the specification lists, so it cannot silently go blind
required="openssl dialog cracklib-check saslpasswd2 sqlite3 nft mariadb php logger stty tlania-change-language tlania-change-sip amportal"
for c in $required; do
    # shellcheck disable=SC2086
    grep -qw -- "$c" $scripts && ok "$c is used by the first boot scripts" || bad "$c is no longer used: update the list"
done
for c in openssl dialog cracklib-check saslpasswd2 sqlite3 nft logger stty tlania-change-language tlania-change-sip amportal; do
    in_list "$c" "$(sed 's|.*/||' <<< "$cmds")" && ok "extraction finds $c" || bad "extraction misses $c: $(echo $cmds)"
done
cmds=$(printf '%s\n' $cmds $required | sort -u)

# --- resolution ---
own_files=" tlania-firstboot generate_self_signed.sh tlania-admin-passwords "
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
# resolve <command>: prints the verdict; exit 0 when the command is accounted for
resolve() {
    local c=$1 base=${1##*/} path owner p dp
    if [ "${c#/}" != "$c" ]; then path=$c; else path=$(command -v "$c" 2>/dev/null || true); fi
    owner=
    if [ -n "$path" ] && [ -e "$path" ]; then
        for p in "$(readlink -f "$path")" "$path"; do
            owner=$(dpkg -S "$p" 2>/dev/null | grep -v '^diversion' | head -1 | sed 's/: .*//; s/, .*//')
            [ -n "$owner" ] && break
        done
    fi
    if [ -n "$owner" ]; then
        if in_list "$owner" "$depends"; then echo "$base -> $owner (Depends)"; return 0; fi
        if [ "$(dpkg-query -W -f='${Essential}' "$owner" 2>/dev/null)" = yes ]; then
            echo "$base -> $owner (Essential)"; return 0
        fi
    fi
    dp=$(deployed_pkg "$base")
    if [ -z "$dp" ] && [ -n "$owner" ]; then
        echo "$base -> $owner, which is neither in Depends of $P nor Essential"; return 1
    elif [ -z "$dp" ]; then
        echo "$c: no package owns it (dpkg -S) and it is not a documented deployed program"; return 1
    elif [ "$dp" = - ]; then
        echo "$base: optional, not packaged ($(awk -v c="$base" '$1 == c { $1 = $2 = ""; print }' <<< "$DEPLOYED" | sed 's/^ *//'))"
    elif in_list "$dp" "$depends" || in_list "$dp" "$recommends"; then
        echo "$base: deployed by $dp (Depends/Recommends of $P)"
    else
        echo "$base: deployed by $dp, which is neither in Depends nor in Recommends of $P"; return 1
    fi
}
for c in $cmds; do
    case $own_files in *" ${c##*/} "*) continue ;; esac
    case $(type -t "${c##*/}" 2>/dev/null) in builtin|keyword) continue ;; esac
    if msg=$(resolve "$c"); then ok "$msg"; else bad "$msg"; fi
done

# negative controls: a program nobody owns, and an owned program outside Depends, both fail
msg=$(resolve "no-such-tlania-program-$$") && bad "unowned command accepted: $msg" \
    || ok "negative control: an unowned command fails ($msg)"
msg=$(depends=$(grep -vx openssl <<< "$depends"); resolve openssl) && bad "openssl accepted without Depends: $msg" \
    || ok "negative control: openssl without Depends: openssl fails ($msg)"

echo "pass=$pass fail=$fail"
[ "$fail" = 0 ]
