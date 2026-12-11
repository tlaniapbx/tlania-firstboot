#!/bin/bash
# Par TLS autofirmado del servidor web, creado una sola vez (primer arranque, tlania-admin-passwords).
# - Las rutas, el grupo de la llave y la unidad del servidor web provienen de la capa de plataforma: file.tls_key,
#   file.tls_cert (bajo dir.tls), group.tls_key, unit.apache, file.apache_ssl_vhost.
# - Un par existente se conserva: no se escribe, habilita ni recarga nada, y antes de esa comprobación solo se leen
#   las dos claves del par (una clave opcional ausente nunca hace fallar un sistema ya configurado).
# - La llave se crea con umask 077 en un archivo temporal, recibe el grupo ssl-cert y el modo 0640,
#   y luego se renombra a su lugar: nunca es legible por otros. Sin el grupo ssl-cert
#   no se crea nada (salida 1).
# - Justo después de colocar un par nuevo, el sitio HTTPS de Tlania (file.apache_ssl_vhost de la
#   capa, sites-available/tlania-ssl.conf de tlania-framework) se habilita con a2ensite, y luego
#   se recarga la unidad del servidor web (systemctl reload-or-restart: se inicia cuando no está
#   en ejecución) y sirve el sitio. Sin el archivo del sitio (tlania-framework no instalado) solo
#   se crea el par; un par existente no cambia nada (un administrador que deshabilitó el
#   sitio lo mantiene deshabilitado).
# - Estado de salida: 0 hecho, 1 no se creó el par, 2 datos de plataforma ilegibles, 3 el par se creó
#   pero falló la habilitación del sitio o la recarga del servidor web (se nombra en stderr).
# - extendedKeyUsage serverAuth,clientAuth (lo exige macOS para certificados autofirmados)
#   y subjectAltName DNS:<nombre del host>[,DNS:<nombre completo>] (los navegadores ignoran el CN) van en la línea de comandos de openssl; el
#   openssl.cnf del sistema solo se lee (v3_req), nunca se edita.
set -u

# como root solo cuenta el archivo de datos de plataforma instalado
[ "$(id -u)" -eq 0 ] && unset TLANIA_PLATFORM_FILE
# shellcheck source=/dev/null
. /usr/share/tlania/platform.sh || exit 2
KEY=$(platform_get file.tls_key) || exit 2
CRT=$(platform_get file.tls_cert) || exit 2

[ -e "$KEY" ] && [ -e "$CRT" ] && exit 0

TLS_DIR=$(platform_get dir.tls) || exit 2
KEY_GROUP=$(platform_get group.tls_key) || exit 2
UNIT=$(platform_unit apache) || exit 2
# opcional: sin él el par se crea de todos modos, solo que no se habilita el sitio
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
# Apache usa como nombre del servidor el nombre completo del resolvedor (hostname -f, p. ej.
# tlania.localdomain); si el certificado solo nombra el corto, avisa AH01909 en cada arranque.
# El subjectAltName nombra los dos (el completo solo si es válido y distinto del corto).
SAN="DNS:${FQDN}"
FULL=$(hostname -f 2>/dev/null) || FULL=
if [ -n "${FULL}" ] && [ ${#FULL} -le 59 ] && [ "${FULL}" != "${FQDN}" ]; then
   SAN="${SAN},DNS:${FULL}"
fi

openssl genrsa -out "$tmpkey" 2048 2>/dev/null || fail
{ chgrp "$KEY_GROUP" "$tmpkey" && chmod 0640 "$tmpkey"; } || fail
openssl req -new -key "$tmpkey" -x509 -sha256 -days 824 -set_serial $RANDOM -extensions v3_req \
    -addext 'extendedKeyUsage = serverAuth,clientAuth' -addext "subjectAltName = ${SAN}" \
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

# Para inspeccionar el certificado desde la línea de comandos:
# openssl x509 -text -noout -in <file.tls_cert>

rc=0
# el sitio HTTPS necesita este par (tlania-framework lo deja deshabilitado hasta que exista)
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
