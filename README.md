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

Este fork ([tlaniapbx/firstboot](https://github.com/tlaniapbx/firstboot)) es parte del port
de Issabel a AlmaLinux 10, PHP 8.5 y MariaDB 11.8 (ver
[tlaniapbx/framework](https://github.com/tlaniapbx/framework)). La rama `main` contiene el
trabajo; `master` es una copia sin cambios del original.

**Cambios respecto del original:** el spec RPM se instala en EL10.

- Las versiones 11.x de MariaDB (por ejemplo `mariadb11.8` en EL10) no proveen los nombres
  `mariadb` ni `mariadb-server`, así que el spec pide `/usr/bin/mysql` y
  `(mariadb-server or mariadb-server-any)`.
- Las dependencias de archivo `/bin/cp` se reemplazan por `coreutils`: con usrmerge, dnf no
  puede resolver `/bin/cp`.
- `issabel-admin-passwords` aplica el modo `0644` a la base de SASL en la ruta que usa EL10,
  `/etc/sasl2/sasldb2`. Antes buscaba `/etc/sasldb2`, que en EL10 no existe: el `chmod`
  fallaba con un aviso de PHP en cada ejecución y la base quedaba en `0600`.
- Al cambiar la contraseña de AMI, `issabel-admin-passwords` escribe `manager.conf`, recarga
  el manager de Asterisk y recién después regenera issabelPBX (`module_admin reload`,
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
- `manager.conf`, `amportal.conf`, los demás `/etc/asterisk/*.conf` y `/etc/issabel.conf` se
  escriben de forma atómica (archivo temporal en el mismo directorio y `rename`), conservando
  modo y dueño; `/etc/issabel.conf` queda siempre en 0600 `asterisk:asterisk`. Si una
  escritura falla, el comando termina con error en lugar de dejar la BD y los archivos
  desalineados.
- `--cli` imprime texto plano en lugar de abrir cuadros de `dialog`.
- La contraseña web de `admin` se guarda en `acl_user.password_hash` con el formato de
  issabel-framework (`pbkdf2_sha256$600000$<sal>$<derivada>`; agrega la columna si falta), y
  `md5_password` queda vacío salvo que `admin` sea usuario de portknock.
- Prueba: `php tests/admin_passwords_test.php`.

**Primer arranque:** `issabel-firstboot.service` (unidad empaquetada, sin script SysV) corre
`/usr/libexec/issabel-firstboot` en `tty1` solo mientras haya trabajo pendiente: contraseñas sin
definir (`/var/lib/issabel-firstboot/pending`, lo crea el paquete), el paso del firewall pendiente
(`firewall-pending`) o `install_amp` diferido por issabelPBX (`/installamp`). En ese paso ejecuta
`install_amp` si quedó pendiente (si falla, no fija contraseñas y se reintenta en el siguiente
arranque; tras 3 fallos, contados en `/var/lib/issabel-firstboot/installamp-attempts`, ya no se
reintenta al arrancar: el motivo queda en el journal y `/installamp` queda para el administrador,
que corrige la causa y borra el contador), fija las contraseñas y activa el firewall de Issabel
(tabla nftables `inet issabel`) en lugar de firewalld, como *Seguridad → Firewall → Activate
FireWall*, sin un momento sin filtrado: una tabla temporal `inet issabel_firstboot_guard` (solo
tráfico establecido y loopback) filtra mientras firewalld se detiene y las reglas cargan; firewalld
se desactiva solo cuando las reglas están verificadas. Si las reglas no cargan, firewalld vuelve a
arrancar. Cada paso conserva su marcador hasta terminar bien, así un arranque posterior reintenta
solo el paso que falló (nunca los diálogos de contraseñas ya fijadas). Sin diálogos: un archivo de respuestas
`/etc/issabel-firstboot.answers` (root, modo `0600`) con las líneas
`ISSABEL_MARIADB_PASSWORD=...` e `ISSABEL_ADMIN_PASSWORD=...` se lee una sola vez y se borra
antes de aplicar las contraseñas (nunca en argv ni en el journal); un archivo con otro dueño o
modo se borra sin usarse y se muestran los diálogos.

**Configuración sin interacción:** además del primer arranque, las contraseñas se pueden fijar
sin terminal:

```bash
issabel-admin-passwords --cli init '<contraseña-root-de-mariadb>' '<contraseña-admin>'
```

Las contraseñas solo pueden tener letras, números, espacios y `.@=_!-`.

**Problemas conocidos** (sin cambios respecto del original):

- `issabel-admin-passwords` actualiza `asterisk.ampusers` (de issabelPBX) antes que el
  `acl.db` de la interfaz web, y se detiene en el primer error. Por eso, sin issabelPBX
  instalado no fija la contraseña del administrador web.
- La base de SASL queda en `0644`, legible para cualquier usuario local, y guarda la contraseña
  del usuario `cyrus`. Es el modo que Issabel siempre usó; conviene restringirlo (por ejemplo,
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
- `issabel-admin-passwords --cli init` (sin argumentos) toma las contraseñas de
  `ISSABEL_MARIADB_PASSWORD` e `ISSABEL_ADMIN_PASSWORD`, para que no queden visibles en `ps`.
- El servicio `issabel-firstboot` muestra los diálogos de contraseñas en `tty1`, antes del login
  (con `chvt 2` el getty de esa terminal lo mataba con SIGHUP y los diálogos no aparecían).

Créditos y licencia
----

Tlania está basada en [Issabel](https://www.issabel.org/) y es software de código abierto. Este repositorio conserva las licencias y los avisos de copyright del software original (ver la etiqueta `License` del paquete y las cabeceras de cada archivo).

La modernización de esta versión (AlmaLinux 10, PHP 8.5, Asterisk 24 y MariaDB 11.8) fue realizada por **Evert Daniel Romero Garrido** ([taniapbx@gmail.com](mailto:taniapbx@gmail.com)).
