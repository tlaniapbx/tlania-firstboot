```
  ___               _          _ 
 |_ _|___ ___  __ _| |__   ___| |
  | |/ __/ __|/ _` | '_ \ / _ \ |
  | |\__ \__ \ (_| | |_) |  __/ |
 |___|___/___/\__,_|_.__/ \___|_|
```

Tlania es una distribución y una interfaz gráfica de código abierto para sistemas de comunicaciones unificadas, basada en [Issabel](https://www.issabel.org/ "Sitio de Issabel").

Usa como núcleo el software de PBX de código abierto [Asterisk©](http://www.asterisk.org/ "Página de Asterisk").

First Boot
----

Este módulo contiene utilidades y configuraciones que no se pueden preparar al instalar desde
la imagen ISO, y por eso se aplican en el primer arranque del sistema recién instalado.

Modernización (este fork)
----

Este fork ([tlaniapbx/tlania-firstboot](https://github.com/tlaniapbx/tlania-firstboot)) es parte del port
de Tlania a Debian 13 (antes AlmaLinux 10), PHP 8.4 y MariaDB 11.8 (ver
[tlaniapbx/tlania-framework](https://github.com/tlaniapbx/tlania-framework)). La rama `main` contiene el
trabajo; `master` es una copia sin cambios del original.

**Paquete Debian (rama `debian13`):** el paquete es `tlania-firstboot` (`debian/`, formato
`3.0 (native)`); el spec RPM y la CI de EL10 ya no están en esta rama.

```bash
# construir (en debian:13, desde la raíz del repositorio)
apt-get build-dep ./
dpkg-buildpackage -us -uc -b
# instalar (necesita tlania-config-helpers, de tlania-config_helpers)
apt-get install ../tlania-config-helpers_*_all.deb ../tlania-firstboot_*_all.deb
```

- Las unidades `tlania-firstboot.service` y `amportal-reload.service` quedan habilitadas al
  instalar y el paquete nunca las inicia: corren en el siguiente arranque mientras haya un paso
  pendiente.
- El paso de primer arranque y `generate_self_signed.sh` están en `/usr/libexec/tlania-firstboot/`
  (nada bajo `/usr/local`).
- `postinst` (instalación y actualización): crea `/etc/tlania.conf` vacío en `0600` si falta
  (nunca lo reescribe; agrega la línea `cyrususerpwd=tlania` solo si falta, como el RPM); crea
  `/var/lib/tlania-firstboot/pending` mientras `/etc/tlania.conf` no tenga `mysqlrootpwd=` (un
  sistema ya configurado no vuelve a pasar por el primer arranque); los permisos de
  `asteriskuser` (`compat-dbscripts/02-asteriskuser-password.sql`) se encolan en
  `/var/spool/tlania-mysqldbscripts` solo mientras el primer arranque está pendiente, porque
  solo él aplica esa cola; en un sistema ya configurado se aplican por el socket de root de
  MariaDB si está en marcha, o se informa el comando. Al final borra la cuenta `root@'%'`
  heredada (`tlania-admin-passwords --drop-implicit-remote-root`); si falla, lo informa y la
  instalación sigue.
- `purge` borra `/var/lib/tlania-firstboot`, los permisos encolados y la cola si queda vacía;
  `/etc/tlania.conf` nunca se borra (guarda credenciales que leen otros paquetes).
- Al crear el par TLS, `generate_self_signed.sh` habilita el sitio HTTPS de Tlania
  (`tlania-ssl`, de tlania-framework) y recarga Apache con `systemctl reload-or-restart` sobre
  la unidad de la capa de plataforma. Si el par ya existe termina con 0 sin leer otras claves de
  la capa ni tocar nada. Si falla `a2ensite` o la recarga, lo informa con el nombre de la unidad
  y termina con 3 (el par queda creado); `tlania-admin-passwords` muestra ese aviso en lugar de
  descartarlo.
- Después del `install_amp` diferido, de `sip2pjsip` y de los ganchos post-install-amp, el
  primer arranque reinicia Asterisk (`systemctl restart` de `unit.asterisk`): tlania-asterisk no
  instala `/etc/asterisk`, así que Asterisk arrancó sin configuración y una recarga no carga
  módulos como `pbx_config`. Un reinicio fallido se informa y queda en
  `/var/log/install_tlaniaPBX.log`.
- `amportal-reload.service` se ordena después de `tlania-firstboot.service`: no recarga
  tlaniaPBX mientras el primer arranque cambia contraseñas o ejecuta `install_amp`.
- Dependencias: todo programa que ejecuta el primer arranque viene de un paquete de `Depends`
  (por ejemplo `openssl`, `nftables`, `systemd`) o esencial; los programas de otros paquetes de
  Tlania (`amportal`, `fwconfig`, `asterisk`, `a2ensite`) se usan solo si están instalados y sus
  paquetes van en `Recommends`. Lo comprueba `tests/depends_test.sh`.
- Instalación con d-i: d-i impide iniciar servicios en `/target`, así que `apt-get install
  tlania` deja `/var/lib/tlania-firstboot/pending` e `/installamp`; el primer arranque hace el
  trabajo diferido sin red.
- Pruebas del paquete: `tests/deb_package_test.sh`, `tests/firstboot_unit_test.sh`,
  `tests/no_patreon_dialog_test.sh` y `tests/depends_test.sh` (leen el `.deb` de
  `$TLANIA_DEB_DIR`) y `tests/deb_lifecycle_test.sh` (como root: instalación,
  actualización, remove y purge). La CI es `.github/workflows/deb13.yml`.
- `tlania-admin-passwords` toma la ruta y el grupo de la base SASL de la capa de plataforma
  (`/etc/sasldb2`, grupo `sasl` en Debian); las rutas de EL quedan como respaldo para datos
  restaurados de un sistema anterior.
- `generate_self_signed.sh` crea una sola vez el par TLS en las rutas de la capa de plataforma
  (`/etc/ssl/tlania/tlania.{crt,key}`), clave `0640 root:ssl-cert`, con extendedKeyUsage
  serverAuth,clientAuth y subjectAltName `DNS:<nombre del equipo>` (los navegadores ignoran el
  CN) por línea de comandos; ya no edita `openssl.cnf`.
- La contraseña de root de MariaDB se fija con `ALTER USER … IDENTIFIED VIA unix_socket OR
  mysql_native_password`, que conserva el acceso de root por socket en Debian.
- Al cambiar la contraseña de AMI, `tlania-admin-passwords` escribe `manager.conf`, recarga
  el manager de Asterisk y recién después regenera tlaniaPBX (`module_admin reload`,
  `retrieve_conf`). Antes regeneraba primero, con la contraseña nueva en la base y la vieja en
  Asterisk: el primer arranque dejaba unos 30 segundos de fallos de login de AMI, errores
  `FATAL` de `retrieve_conf` y la notificación `RCONFFAIL`.
- La contraseña de AMI se escribe en `manager.conf` con PHP, sin pasar por `sed` en un shell
  (que fallaba con `/`, `&` o comillas y permitía inyectar comandos).
- Termina con código distinto de 0 cuando la actualización de contraseñas imprime `FATAL`.
- `check_mysql_running()` inicia MariaDB solo cuando no está corriendo (con `systemctl`); la
  condición estaba invertida.
- El cliente SQL es `mariadb` (con `mysql` como respaldo: en MariaDB 11.8 es un alias
  obsoleto); la contraseña de root viaja solo en `MYSQL_PWD` del proceso hijo, nunca en argv.
- `manager.conf`, `amportal.conf`, los demás `/etc/asterisk/*.conf` y `/etc/tlania.conf` se
  escriben de forma atómica (archivo temporal en el mismo directorio y `rename`), conservando
  modo y dueño; `/etc/tlania.conf` queda siempre en 0600 `asterisk:asterisk`. Si una
  escritura falla, el comando termina con error en lugar de dejar la BD y los archivos
  desalineados.
- `--cli` imprime texto plano en lugar de abrir cuadros de `dialog`.
- La contraseña web de `admin` se guarda en `acl_user.password_hash` con el formato de
  tlania-framework (`pbkdf2_sha256$600000$<sal>$<derivada>`; agrega la columna si falta), y
  `md5_password` queda vacío salvo que `admin` sea usuario de portknock.
- Prueba: `php tests/admin_passwords_test.php`.

**Primer arranque:** `tlania-firstboot.service` (unidad empaquetada, sin script SysV) corre
`/usr/libexec/tlania-firstboot/tlania-firstboot` en `tty1` solo mientras haya trabajo pendiente: contraseñas sin
definir (`/var/lib/tlania-firstboot/pending`, lo crea el paquete), el paso del firewall pendiente
(`firewall-pending`) o `install_amp` diferido por tlaniaPBX (`/installamp`). En ese paso ejecuta
`install_amp` si quedó pendiente (si falla, no fija contraseñas y se reintenta en el siguiente
arranque; tras 3 fallos, contados en `/var/lib/tlania-firstboot/installamp-attempts`, ya no se
reintenta al arrancar: el motivo queda en el journal y `/installamp` queda para el administrador,
que corrige la causa y borra el contador), fija las contraseñas y activa el firewall de Tlania
(tabla nftables `inet tlania`), como *Seguridad → Firewall → Activate FireWall*: una tabla
temporal `inet tlania_firstboot_guard` (solo tráfico establecido y loopback) filtra mientras las
reglas cargan; si `firewalld.service` está activo (no viene en Debian) se detiene y se desactiva
antes. La tabla temporal se quita siempre, también si la carga falla (dejarla bloquearía SSH y la
web en cada arranque); el paso se reintenta en el siguiente arranque. Cada paso conserva su marcador hasta terminar bien, así un arranque posterior reintenta
solo el paso que falló (nunca los diálogos de contraseñas ya fijadas). Sin diálogos: un archivo de respuestas
`/etc/tlania-firstboot.answers` (root, modo `0600`) con las líneas
`TLANIA_MARIADB_PASSWORD=...` y `TLANIA_ADMIN_PASSWORD=...` se conserva hasta que el primer
arranque termina (sin marcadores pendientes, o solo un `/installamp` abandonado) y se borra
entonces: un paso fallido o un corte de luz a mitad de `install_amp` se reanuda sin intervención
con las mismas respuestas en el siguiente arranque. Las contraseñas nunca van en argv ni en el
journal; un archivo con otro dueño o modo, o incompleto, se borra sin usarse y se muestran los
diálogos.

**Configuración sin interacción:** además del primer arranque, las contraseñas se pueden fijar
sin terminal:

```bash
tlania-admin-passwords --cli init '<contraseña-root-de-mariadb>' '<contraseña-admin>'
```

Las contraseñas solo pueden tener letras, números, espacios y `.@=_!-`.

**Problemas conocidos** (sin cambios respecto del original):

- `tlania-admin-passwords` actualiza `asterisk.ampusers` (de tlaniaPBX) antes que el
  `acl.db` de la interfaz web, y se detiene en el primer error. Por eso, sin tlaniaPBX
  instalado no fija la contraseña del administrador web.
- La base de SASL queda en `0644`, legible para cualquier usuario local, y guarda la contraseña
  del usuario `cyrus`. Es el modo que Tlania siempre usó; conviene restringirlo (por ejemplo,
  `0640` con el grupo del servicio de correo) cuando se porte el módulo de correo.

Licencia
----

GPLv2 o posterior. Texto oficial del aviso de licencia:

>This program is free software; you can redistribute it and/or
>modify it under the terms of the GNU General Public License
>as published by the Free Software Foundation; either version 2
>of the License, or (at your option) any later version.

>This program is distributed in the hope that it will be useful,
>but WITHOUT ANY WARRANTY; without even the implied warranty of
>MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
>GNU General Public License for more details.

>You should have received a copy of the GNU General Public License
>along with this program; if not, write to the Free Software
>Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston, MA  02110-1301, USA.
- `tlania-admin-passwords --cli init` (sin argumentos) toma las contraseñas de
  `TLANIA_MARIADB_PASSWORD` y `TLANIA_ADMIN_PASSWORD`, para que no queden visibles en `ps`.
- El servicio `tlania-firstboot` muestra los diálogos de contraseñas en `tty1`, antes del login
  (con `chvt 2` el getty de esa terminal lo mataba con SIGHUP y los diálogos no aparecían).

Créditos y licencia
----

Tlania está basada en [Issabel](https://www.issabel.org/) y es software de código abierto. Este repositorio conserva las licencias y los avisos de copyright del software original (ver la etiqueta `License` del paquete y las cabeceras de cada archivo).

La modernización de esta versión (AlmaLinux 10, PHP 8.5, Asterisk 24 y MariaDB 11.8) fue realizada por **Evert Daniel Romero Garrido** ([taniapbx@gmail.com](mailto:taniapbx@gmail.com)).
