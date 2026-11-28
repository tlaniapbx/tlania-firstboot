<!--
SPDX-FileCopyrightText: 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
SPDX-License-Identifier: GPL-3.0-or-later
-->
# Copyright - tlania-firstboot

Not legal advice and not a legal certification of compliance. Facts below come from file headers,
`NOTICE`, `THIRD_PARTY.md` and git history; unknown values are `NOASSERTION`.

Tlania PBX is an independent open source project based on Issabel 5. Original copyright notices
are kept verbatim in every file (see `docs/legal/PROVENANCE.md` for the origin of this repository).
The Tlania credit holder is Evert Daniel Romero Garrido <tlaniapbx@gmail.com>; it is recorded only for
verified own modifications or original files, never for upstream code.

## Holders per component

| Component | Holders | Original or modified | License |
|---|---|---|---|
| tlania-admin-passwords | 2006 Palosanto Solutions S. A.; 2023 Issabel Foundation; The Initial Developer of the Original Code is PaloSanto Solutions (header :11-13, :19-20, :32-33) | Modified by Tlania (modifications 2026 Evert Daniel Romero Garrido) | GPL-2.0-only (header "(GPL) Version 2") |
| tlania-firstboot, change-passwords, generate_self_signed.sh, systemd unit, compat-dbscripts/ (inherited) | Issabel Foundation and contributors; PaloSanto Solutions S.A. (collective names from NOTICE) | Modified for Debian 13 | No header: license not determined |

## Original and Tlania work

- Original: tlania-admin-passwords:13-14 says "(GPL) Version 2" with no later-version clause: GPL-2.0-only (S19). All other source files carry no license header. LICENSE is GPLv3 and NOTICE says GPL-3.0-or-later; README said GPLv2 or later. Per-file original license of header-less files: NOASSERTION.
- Tlania modifications: First-boot service rework for Debian 13 (resumable steps, SQLite access, self-signed certificate generation), tests, Debian packaging, CI and documentation, committed by Evert Daniel Romero Garrido; the oldest history entries are by Nicolas Gudino and other upstream contributors.

## Per-file license exception

`tlania-admin-passwords` is GPL-2.0-only by its own header (`tlania-admin-passwords:29` "(GPL) Version 2";
SPDX tag at line 16; no later-version clause). It is a separate script that `tlania-firstboot` starts as its
own process (`tlania-firstboot:50`), not code linked into the rest of the package, which is declared
GPL-3.0-or-later. Whether that arrangement is compatible is not decided here; it is flagged for legal
review (tlania-distro, `docs/legal/LEGAL-RISKS.md` R-006).

## Pending

- Files without a license header are mapped in `REUSE.toml` to `LicenseRef-Tlania-Unresolved` (license not
  determined, no license granted by the placeholder). Incident register: `tlania-distro/reports/license-audit/unresolved-licenses.csv` (UL-007).
- Logo and art under `docs/images/` have no documented license or author (media incident MED-01).
