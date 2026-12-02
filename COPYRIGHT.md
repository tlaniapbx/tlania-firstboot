<!--
SPDX-FileCopyrightText: 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
SPDX-License-Identifier: GPL-3.0-or-later
-->
# Copyright - tlania-firstboot

Este documento no constituye asesoría legal ni una certificación de cumplimiento legal. Los datos
provienen de las cabeceras de los archivos, de `NOTICE`, de `THIRD_PARTY.md` y del historial de git;
los valores desconocidos se escriben `NOASSERTION`.

Tlania PBX es un proyecto independiente de código abierto basado en Issabel 5. Los avisos de
copyright originales se conservan sin cambios en cada archivo (el origen de este repositorio está
descrito en `docs/legal/PROVENANCE.md`). El titular del crédito de Tlania es Evert Daniel Romero
Garrido <tlaniapbx@gmail.com>; se registra solo para modificaciones propias verificadas o para
archivos originales, nunca para código de origen externo (*upstream*).

## Titulares por componente

| Componente | Titulares | Original o modificado | Licencia |
|---|---|---|---|
| tlania-admin-passwords | 2006 Palosanto Solutions S. A.; 2023 Issabel Foundation; The Initial Developer of the Original Code is PaloSanto Solutions (cabecera :11-13, :19-20, :32-33) | Modificado por Tlania (modificaciones 2026 Evert Daniel Romero Garrido) | GPL-2.0-only (cabecera «(GPL) Version 2») |
| tlania-firstboot, change-passwords, generate_self_signed.sh, unidad de systemd, compat-dbscripts/ (heredados) | Issabel Foundation and contributors; PaloSanto Solutions S.A. (nombres colectivos de `NOTICE`) | Modificados para Debian 13 | Sin cabecera: licencia no determinada |

## Original y trabajo de Tlania

- **Original:** tlania-admin-passwords:13-14 dice «(GPL) Version 2» sin cláusula de versión posterior: GPL-2.0-only. Todos los demás archivos fuente no llevan cabecera de licencia. `LICENSE` es GPLv3 y `NOTICE` dice GPL-3.0-or-later. Licencia original por archivo de los archivos sin cabecera: NOASSERTION.
- **Modificaciones de Tlania:** rediseño del servicio de primer arranque para Debian 13 (pasos reanudables, acceso a SQLite, generación de certificado autofirmado), pruebas, empaquetado de Debian, CI y documentación, confirmados por Evert Daniel Romero Garrido; las entradas más antiguas del historial son de Nicolas Gudino y otros colaboradores del proyecto original.
- Los avisos de copyright, los autores, los titulares y los avisos de licencia originales se conservan sin cambios; no se quitó ni se reemplazó ninguno.
- El crédito de Tlania se añade solo para modificaciones verificadas o archivos originales, nunca para código heredado.
- El texto de la cabecera de cada archivo determina su licencia; las etiquetas de `LICENSE`, `NOTICE`, `README.md` y `debian/copyright` no la sustituyen.
- Los componentes de terceros conservan sus propios titulares y licencias (ver `THIRD_PARTY.md`).

## Archivos sin licencia determinada

Los archivos sin cabecera de licencia se asignan en `REUSE.toml` a `LicenseRef-Tlania-Unresolved`:
la licencia no está determinada y ese marcador no concede ninguna licencia. El registro de casos
pendientes está en `reports/license-audit/unresolved-licenses.csv`, en el repositorio
[tlania-distro](https://github.com/tlaniapbx/tlania-distro).

El logotipo y el arte de `docs/images/` no tienen licencia ni autor documentados: el titular
declarado es Evert Daniel Romero Garrido y la licencia no está determinada.

La distribución Tlania deriva de Issabel (Issabel Foundation and contributors), que a su vez deriva
de Elastix (PaloSanto Solutions S.A.); issabelPBX deriva de FreePBX 2.x. El linaje se conserva en
`NOTICE`. El nombre y el logotipo de Tlania, como marca, no están licenciados por la concesión de
derechos de autor.

## Excepción de licencia por archivo

`tlania-admin-passwords` es GPL-2.0-only según su propia cabecera (`tlania-admin-passwords:29`
«(GPL) Version 2»; etiqueta SPDX en la línea 16; sin cláusula de versión posterior). Es un script
independiente que `tlania-firstboot` inicia como proceso propio (`tlania-firstboot:50`), no código
enlazado con el resto del paquete, que se declara GPL-3.0-or-later. Aquí no se decide si esa
combinación es compatible: está señalada para revisión legal (tlania-distro,
`docs/legal/LEGAL-RISKS.md`).
