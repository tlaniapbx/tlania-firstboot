<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/logo-horizontal-fondo-oscuro-640.png">
    <img src="docs/images/logo-horizontal-640.png" alt="Logotipo de Tlania PBX: emblema de la T con greca y el nombre TLANIA PBX" width="420">
  </picture>
</p>

<h1 align="center">Primer arranque de Tlania</h1>

<p align="center">
  <strong>Deja la central lista y segura la primera vez que se enciende.</strong><br>
  Parte de <strong>Tlania</strong> · Basado en <strong>Issabel 5</strong> · Software libre<br>
  <strong>Versión 0.1.0-beta.1 (beta)</strong>
</p>

> **Versión beta.** Tlania funciona de punta a punta y las funciones de la versión 0.1.0 ya están
> definidas, pero sigue en pruebas y corrección de errores: todavía puede cambiar y tener errores.
> Recomendamos probarla en equipos de prueba y no en una central que esté dando servicio. Los
> comentarios y reportes de errores son bienvenidos.

<p align="center">
  <img src="docs/images/greca_escalonada_piramide.png" alt="" width="820">
</p>

## ¿Qué es?

**Primer arranque** se encarga de los ajustes que solo pueden hacerse en el equipo ya
instalado: en el primer encendido pide las contraseñas, termina de preparar la central y
activa la protección de red.

## ¿Qué permite hacer?

- **Pedir las contraseñas** del administrador web y de la base de datos, en pantalla o desde
  un archivo de respuestas para instalaciones sin teclado.
- **Terminar de preparar la central** y reiniciarla con la configuración completa.
- **Activar el firewall** de Tlania desde el primer momento.
- **Crear el certificado** para entrar a la consola web por HTTPS.
- **Reintentar solo lo pendiente:** si algo falla, el siguiente arranque retoma el paso que
  faltó.
- **Cambiar contraseñas después**, con una herramienta para el administrador.

## Dentro de Tlania

Se ejecuta una sola vez, justo después de instalar Tlania desde la ISO o por red.

Como todo Tlania, habla español de México de serie: los mensajes de voz que escuchan quienes
llaman los pone **Tania**, la mascota del proyecto (ver [tlania-sounds-es-mx](https://github.com/tlaniapbx/tlania-sounds-es-mx)).

## Cómo obtenerlo

Viene incluido en Tlania. Se instala con la **imagen de instalación (ISO)** o con la
**instalación por red** sobre un Debian 13 recién instalado; las instrucciones, descargas y el
manual del usuario están en [tlania-distro](https://github.com/tlaniapbx/tlania-distro). Una vez instalado se administra desde el
navegador y se mantiene al día con las actualizaciones del sistema.

## Sobre qué funciona

Tlania usa una base moderna y con soporte a largo plazo: **Debian 13**, **Asterisk 24 LTS**,
**PHP 8.4** y **MariaDB**.

Tlania sigue [Versionado Semántico](https://semver.org/lang/es/): la versión actual es una
versión alfa y **1.0.0** será la primera versión estable. Los detalles están en el README de
[tlania-distro](https://github.com/tlaniapbx/tlania-distro#versiones).

## Basado en Issabel 5

Este componente continúa el trabajo de **Issabel 5**. Se conservan las licencias y los avisos
de autoría del software original; el proyecto se renovó para una plataforma actual y lleva
ahora el nombre de Tlania.

## El proyecto Tlania

Primer arranque de Tlania es una de las piezas del proyecto, que vive en
[github.com/tlaniapbx](https://github.com/tlaniapbx): la consola web
([tlaniaPBX](https://github.com/tlaniapbx/tlaniaPBX)), los módulos (reportes, seguridad, correo,
sistema y más), el motor de telefonía, las voces de Tania y la distribución completa con su
instalador y su manual ([tlania-distro](https://github.com/tlaniapbx/tlania-distro)).

**Para desarrolladores:** la guía para contribuir está en [CONTRIBUTING.md](CONTRIBUTING.md).

## Sobre este repositorio

Este repositorio contiene los scripts del primer arranque (`tlania-firstboot`, `tlania-admin-passwords`,
`change-passwords`, `generate_self_signed.sh`), la unidad de systemd (`tlania-firstboot.service`,
`amportal-reload.service`), los guiones de base de datos de compatibilidad (`compat-dbscripts/`), `debian/` y `tests/`.

Produce un único paquete Debian, `tlania-firstboot` (`Architecture: all`).

Las pruebas están en `tests/` (`bash tests/<nombre>_test.sh` y `php tests/admin_passwords_test.php`); la integración continua
(`.github/ci/deb13.sh`) construye el paquete en Debian 13 y las ejecuta todas.

Si encuentra un problema, repórtelo en los Issues de [github.com/tlaniapbx/tlania-firstboot](https://github.com/tlaniapbx/tlania-firstboot/issues).

## Licencia

La licencia de cada archivo es la que indica su propia cabecera; los archivos sin cabecera tienen licencia sin determinar (`LicenseRef-Tlania-Unresolved` en `REUSE.toml`). `tlania-admin-passwords` conserva su cabecera "(GPL) Version 2" (GPL-2.0-only). Aviso de licencia del programa original, conservado tal cual:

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

Ver también `LICENSE`, `NOTICE`, `COPYRIGHT.md`, `docs/legal/PROVENANCE.md` y las cabeceras de cada archivo.

Los componentes de terceros incluidos conservan su propia licencia; la lista completa, con
sus versiones y licencias, está en `THIRD_PARTY.md`.

Tlania se distribuye con paquetes de Debian 13; Tlania no es Debian ni está respaldada por el
proyecto Debian.

## Aviso sobre terceros

Todos los nombres de productos y empresas son marcas comerciales™ o marcas registradas® de sus
respectivos titulares; su uso no implica afiliación ni respaldo. ASTERISK y DAHDI son marcas
registradas de Digium, Inc.

## Créditos

Tlania está basada en [Issabel 5](https://www.issabel.org/) y es software de código abierto.
Este repositorio conserva las licencias y los avisos de copyright del software original.

Tlania es desarrollada por **Evert Daniel Romero Garrido**
([tlaniapbx@gmail.com](mailto:tlaniapbx@gmail.com)).
