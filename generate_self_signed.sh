#!/bin/bash
# Self-signed TLS pair of the web server, created once (first boot, tlania-admin-passwords).
# - Paths, the key group and the web server unit come from the platform layer: file.tls_key,
#   file.tls_cert (under dir.tls), group.tls_key, unit.apache, file.apache_ssl_vhost.
# - An existing pair is kept: nothing is written, enabled or reloaded, and only the two pair
#   keys are read before that check (a missing optional key never fails a configured system).
# - The key is created under umask 077 in a temporary file, gets group ssl-cert and mode 0640,
#   then is renamed into place: it is never readable by others. Without the ssl-cert group
#   nothing is created (exit 1).
# - Right after a new pair is in place, Tlania's HTTPS site (file.apache_ssl_vhost of the
#   layer, sites-available/tlania-ssl.conf of tlania-framework) is enabled with a2ensite, then
#   the web server unit is reloaded (systemctl reload-or-restart: started when it is not
#   running) and serves it (L22). Without the site file (tlania-framework not installed) only
#   the pair is created; an existing pair changes nothing (an administrator who disabled the
#   site keeps it disabled).
# - Exit status: 0 done, 1 no pair created, 2 platform data unreadable, 3 the pair was created
#   but enabling the site or reloading the web server failed (named on stderr).
# - extendedKeyUsage serverAuth,clientAuth (required by macOS for self-signed certificates)
#   and subjectAltName DNS:<host name> (browsers ignore the CN) go on the openssl command line; the system openssl.cnf is only read (v3_req), never
#   edited (D26).
set -u

# as root only the installed platform data file counts
[ "$(id -u)" -eq 0 ] && unset TLANIA_PLATFORM_FILE
# shellcheck source=/dev/null
. /usr/share/tlania/platform.sh || exit 2
KEY=$(platform_get file.tls_key) || exit 2
CRT=$(platform_get file.tls_cert) || exit 2

[ -e "$KEY" ] && [ -e "$CRT" ] && exit 0

TLS_DIR=$(platform_get dir.tls) || exit 2
KEY_GROUP=$(platform_get group.tls_key) || exit 2
UNIT=$(platform_unit apache) || exit 2
# optional: without it the pair is still created, only the site is not enabled
VHOST=$(platform_get file.apache_ssl_vhost 2>/dev/null) || VHOST=

if ! getent group "$KEY_GROUP" >/dev/null 2>&1; then
    echo "generate_self_signed: group $KEY_GROUP does not exist (package ssl-cert): no certificate created" >&2
    exit 1
fi

for d in "$TLS_DIR" "$(dirname "$KEY")" "$(dirname "$CRT")"; do
    if [ ! -d "$d" ] && ! { mkdir -p "$d" && chmod 0755 "$d"; }; then
        echo "generate_self_signed: cannot create $d" >&2
        exit 1
    fi
done

umask 077
tmpkey=$(mktemp "$(dirname "$KEY")/.tlania-key.XXXXXX") || exit 1
tmpcrt=$(mktemp "$(dirname "$CRT")/.tlania-crt.XXXXXX") || { rm -f "$tmpkey"; exit 1; }
trap 'rm -f "$tmpkey" "$tmpcrt"' EXIT
fail() { echo "generate_self_signed: cannot create $KEY / $CRT" >&2; exit 1; }

FQDN=$(hostname)
if [ -z "${FQDN}" ] || [ ${#FQDN} -gt 59 ]; then
   FQDN=localhost.localdomain
fi

openssl genrsa -out "$tmpkey" 2048 2>/dev/null || fail
{ chgrp "$KEY_GROUP" "$tmpkey" && chmod 0640 "$tmpkey"; } || fail
openssl req -new -key "$tmpkey" -x509 -sha256 -days 824 -set_serial $RANDOM -extensions v3_req \
    -addext 'extendedKeyUsage = serverAuth,clientAuth' -addext "subjectAltName = DNS:${FQDN}" \
    -out "$tmpcrt" 2>/dev/null << EOF || fail
--
SomeState
SomeCity
Tlania
PBX
${FQDN}
root@${FQDN}
EOF
{ chmod 0644 "$tmpcrt" && mv -f "$tmpkey" "$KEY" && mv -f "$tmpcrt" "$CRT"; } || fail

# To inspect the certificate from the CLI:
# openssl x509 -text -noout -in <file.tls_cert>

rc=0
# the HTTPS site needs this pair (tlania-framework leaves it disabled until it exists)
if [ -n "$VHOST" ] && [ -f "$VHOST" ] && command -v a2ensite >/dev/null 2>&1; then
    if ! a2ensite -q "$(basename "$VHOST" .conf)" >/dev/null; then
        echo "generate_self_signed: cannot enable the site $(basename "$VHOST" .conf)" >&2
        rc=3
    fi
fi
if ! out=$(systemctl reload-or-restart "$UNIT" 2>&1); then
    echo "generate_self_signed: the TLS pair was created but $UNIT could not be reloaded:" \
        "${out:-no output} (see systemctl status $UNIT)" >&2
    rc=3
fi
exit $rc
