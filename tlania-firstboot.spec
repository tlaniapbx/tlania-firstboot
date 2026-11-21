%define modname firstboot

%if 0%{?rhel} == 7
 %define dist .el7
%endif

Summary: Tlania First Boot Setup
Name:    tlania-firstboot
Version: 5.0.0
Release: 9
License: GPL-3.0-or-later
Group:   Applications/System
Source0: tlania-%{modname}-%{version}.tar.gz
BuildRoot: %{_tmppath}/%{modname}-%{version}-root
BuildArch: noarch
#%if 0%{?el7}
#Requires: mysql, mysql-server, dialog
#%else
# Los streams de MariaDB 11.x (p. ej. mariadb11.8 en EL10) no proveen los nombres
# simples mariadb/mariadb-server: requerir el binario cliente y la capability del servidor.
Requires: /usr/bin/mysql, (mariadb-server or mariadb-server-any), dialog
#%endif
Requires: sed, grep
Requires: coreutils
Requires: cracklib
Requires: tlania-config_helpers

Requires(post): systemd, coreutils, grep
Requires(preun): systemd
Requires(postun): systemd
# activación del firewall en el primer arranque (si tlania-security está instalado)
Requires: sqlite
Obsoletes: elastix-firstboot
Provides: elastix-firstboot
Obsoletes: issabel-firstboot < 5.0.0-8
Provides: issabel-firstboot = %{version}-%{release}

# commands: /bin/chvt
Requires: kbd

Requires: /usr/sbin/saslpasswd2

%description
This module contains (or should contain) utilities and configurations that
cannot be prepared at install time from the ISO image, and are therefore
delayed until the first boot of the newly installed system. The main aim of
this script is to wait until all RPMS are able to either prepare their 
databases on their own, or delegate this task to this package.

%prep
%setup -n %{name}-%{version}

%install
rm -rf $RPM_BUILD_ROOT

mkdir -p $RPM_BUILD_ROOT/var/spool/tlania-mysqldbscripts/
mkdir -p $RPM_BUILD_ROOT/usr/share/tlania-firstboot/
mkdir -p $RPM_BUILD_ROOT/usr/bin/
mkdir -p $RPM_BUILD_ROOT/usr/sbin/
mkdir -p $RPM_BUILD_ROOT/usr/local/sbin/
# Paso de primer arranque y sus unidades systemd, empaquetados (antes %post las escribía con
# heredocs y no pertenecían a ningún paquete; había además un script SysV y chkconfig)
install -D -m 0755 tlania-firstboot $RPM_BUILD_ROOT%{_libexecdir}/tlania-firstboot
install -D -m 0644 tlania-firstboot.service $RPM_BUILD_ROOT%{_prefix}/lib/systemd/system/tlania-firstboot.service
install -D -m 0644 amportal-reload.service $RPM_BUILD_ROOT%{_prefix}/lib/systemd/system/amportal-reload.service
# marcador: contraseñas aún sin definir (lo crea %post, lo borra el primer arranque)
mkdir -p $RPM_BUILD_ROOT/var/lib/tlania-firstboot
touch $RPM_BUILD_ROOT/var/lib/tlania-firstboot/pending
touch $RPM_BUILD_ROOT/var/lib/tlania-firstboot/firewall-pending
touch $RPM_BUILD_ROOT/var/lib/tlania-firstboot/installamp-attempts
cp change-passwords tlania-admin-passwords $RPM_BUILD_ROOT/usr/bin/
cp generate_self_signed.sh $RPM_BUILD_ROOT/usr/local/sbin
mv compat-dbscripts/ $RPM_BUILD_ROOT/usr/share/tlania-firstboot/

%post
if [ $1 -eq 1 ] ; then
    # instalación nueva: el primer arranque pide las contraseñas (los presets llegan con
    # tlania-release; hasta entonces se habilitan aquí, como antes)
    systemctl --no-reload enable tlania-firstboot.service amportal-reload.service > /dev/null 2>&1 || :
fi
systemctl daemon-reload > /dev/null 2>&1 || :
# primer arranque pendiente mientras la contraseña root de MariaDB no esté definida
if ! grep -qs '^mysqlrootpwd=' /etc/tlania.conf ; then
    touch /var/lib/tlania-firstboot/pending
fi

# Los siguientes scripts se colocan en el directorio spool si la base de datos
# correspondiente no existe. Esto es solo temporal y debe eliminarse cuando el
# paquete correspondiente lo haga por sí mismo.
if [ ! -d /var/lib/mysql/asteriskcdrdb ] ; then
	cp /usr/share/tlania-firstboot/compat-dbscripts/02-asteriskuser-password.sql /var/spool/tlania-mysqldbscripts/
fi

# Si se está instalando, el sistema podría tener mysql en ejecución (actualizando desde un RC).
# La contraseña por defecto se escribe en el archivo de configuración.
if [ $1 -eq 1 ] ; then
	if [ -e /var/lib/mysql/mysql ] ; then
		if [ ! -e /etc/tlania.conf ] ; then
			echo "Installing in active system - creating empty /etc/tlania.conf"
                        touch /etc/tlania.conf
		fi
                if [ -f /etc/tlania.conf  ] ; then
                        grep 'cyrususerpwd' /etc/tlania.conf &> /dev/null
                        res=$?
                        if [ $res != 0 ] ; then
                            echo "cyrususerpwd=tlania" >> /etc/tlania.conf
                        fi
                fi

	fi
fi

# Si se está actualizando y no existe /etc/tlania.conf , se genera un archivo por defecto con
# la contraseña heredada para que los módulos nuevos sigan funcionando.
if [ $1 -eq 2 ] ; then
	if [ ! -e /etc/tlania.conf ] ; then
		echo "Updating in active system -  creating empty /etc/tlania.conf"
                touch /etc/tlania.conf
	fi
	if [ -f /etc/tlania.conf  ] ; then
		grep 'cyrususerpwd' /etc/tlania.conf &> /dev/null
		res=$?
		if [ $res != 0 ] ; then
		    echo "cyrususerpwd=tlania" >> /etc/tlania.conf
		fi
	fi
fi

%preun
if [ $1 -eq 0 ] ; then
    systemctl --no-reload disable tlania-firstboot.service amportal-reload.service > /dev/null 2>&1 || :
fi

%postun
systemctl daemon-reload > /dev/null 2>&1 || :

%posttrans
# Sistemas ya instalados: borrar la cuenta root@'%' que creaban las versiones anteriores
# (mismo hash que root@localhost). Solo con MariaDB activo; nunca bloquea la transacción.
if systemctl -q is-active mariadb 2>/dev/null; then
    /usr/bin/tlania-admin-passwords --drop-implicit-remote-root || :
fi

%clean
rm -rf $RPM_BUILD_ROOT

%files
%defattr(-, root, root)
%attr(0755, root, root) %{_libexecdir}/tlania-firstboot
%attr(0644, root, root) %{_prefix}/lib/systemd/system/tlania-firstboot.service
%attr(0644, root, root) %{_prefix}/lib/systemd/system/amportal-reload.service
%dir %attr(0700, root, root) /var/lib/tlania-firstboot
%ghost /var/lib/tlania-firstboot/pending
%ghost /var/lib/tlania-firstboot/firewall-pending
%ghost /var/lib/tlania-firstboot/installamp-attempts
%dir %{_localstatedir}/spool/tlania-mysqldbscripts/
/usr/share/tlania-firstboot/compat-dbscripts/02-asteriskuser-password.sql
/usr/bin/change-passwords
/usr/bin/tlania-admin-passwords
%attr(755, root, root) /usr/local/sbin/generate_self_signed.sh

%changelog
* Sat Nov 21 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-9
- After a successful deferred install_amp the first boot runs the post-install-amp hooks of
  tlaniaPBX (/usr/libexec/tlaniapbx/post-install-amp, when installed), so fresh installs get
  the web single sign-on file of tlania-pbx (F1); part of Tlania 0.1.0 alpha.
- No PHP warning on the console when a spool script removed itself (roundcubedb_webmail.sh) (F2).
- Keys typed between the first-boot dialogs are no longer echoed on tty1 (stty -echo while
  the step runs, terminal state restored on exit) (F3).

* Sat Nov 21 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-8
- Renamed from issabel-firstboot; part of Tlania 0.1.0 alpha.

* Sat Nov 21 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-7
- issabel-admin-passwords sets the MariaDB root password for root@localhost
  only: the host-less GRANT created root@'%' (root accepted from any host).
  The implicit root@'%' (same hash as root@localhost) is dropped when the
  password changes and by %posttrans on installed systems
  (--drop-implicit-remote-root); a root@'%' with its own password is kept.
- First boot no longer shows the Issabel Patreon dialog (and its fake disk
  erase gauge); issabel-patreon is removed.
- License tag in SPDX form (GPL-3.0-or-later), matching the license texts and source headers (license text file added).
- issabel-firstboot.service and amportal-reload.service are packaged files
  (the %%post heredocs wrote them and no package owned them); the SysV script
  /etc/init.d/issabel-firstboot, its rc.d links and the chkconfig fallback are
  gone. The unit runs /usr/libexec/issabel-firstboot only while passwords are
  pending (/var/lib/issabel-firstboot/pending, created by %%post while
  /etc/issabel.conf has no mysqlrootpwd) or install_amp is deferred
  (/installamp); units are disabled on erase.
- First boot accepts an answers file /etc/issabel-firstboot.answers (root,
  0600, ISSABEL_MARIADB_PASSWORD= / ISSABEL_ADMIN_PASSWORD=): read once and
  removed before the passwords are applied, passed to issabel-admin-passwords
  --cli init in the environment only; an unsafe or incomplete file is removed
  unused and the dialogs run.
- First boot activates the Issabel firewall (nftables inet issabel) in the
  same step as the passwords, as Security > Firewall > Activate FireWall does
  (firewalld disabled, first_time = 0, fwconfig --load, exec_in_sys = 1,
  fail2ban started again); if loading fails firewalld is enabled again and the
  step is retried on the next boot. Installed systems (no pending marker) are
  never touched.
- The deferred install_amp (/installamp) removes its marker only after a
  successful run (a failure is retried on the next boot), gets the MariaDB
  root password in IPBX_INSTALL_DBPASS when it is already set, and logs to
  /var/log/install_issabelPBX.log instead of a fixed /tmp file; --cli init
  runs it and creates the self-signed certificate like --init.
- issabel-firstboot.service wants mariadb.service and asterisk.service:
  install_amp needs both running and on a fresh install asterisk.service may
  not be enabled yet.
- First boot firewall hand-over has no moment without filtering: fwconfig
  --load refuses to load while firewalld runs, so a temporary nftables guard
  table (established traffic and loopback only) is installed first; then
  firewalld stops, the rules load and are verified (fwconfig --isactive), and
  only then firewalld is disabled and the guard removed. On failure firewalld
  is started again and the guard stays until firewall-cmd --state reports
  running (systemctl start returns before firewalld loads its rules), or until
  the next boot if firewalld does not come back.
- issabel-admin-passwords --init and --cli init fail (exit 1, no password
  set) when the deferred install_amp fails, so issabel-firstboot keeps its
  markers and does not activate the firewall.
- The first boot steps are retried separately: once the passwords are set
  /var/lib/issabel-firstboot/pending gives way to firewall-pending, so a
  failed firewall step is retried on the next boot without the password step.
- The deferred install_amp is retried at boot at most 3 times (failures
  counted in /var/lib/issabel-firstboot/installamp-attempts); then the unit
  is skipped (ExecCondition issabel-firstboot --needed), the reason is logged
  to the journal and /installamp is left for the administrator.
- issabel-admin-passwords runs install_amp with proc_open() and an argv
  array: PHP >= 7.4, fine on EL10 (8.3/8.4/8.5).
- After a deferred install_amp the first boot also runs sip2pjsip --upgrade
  (as asterisk), like the issabelPBX %posttrans: stored chan_sip devices are
  converted on that path too; a converter failure does not stop the boot.

* Wed Nov 18 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-6
- issabel-firstboot.service shows its dialogs on tty1 before the login
  prompt; "chvt 2" made logind spawn a getty on tty2 whose vhangup killed
  the service (SIGHUP) before any password dialog appeared.

* Wed Nov 18 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-5
- issabel-admin-passwords --cli init|change reads the passwords from
  ISSABEL_MARIADB_PASSWORD / ISSABEL_ADMIN_PASSWORD when they are not given
  as arguments (arguments are visible in ps).

* Wed Nov 18 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-4
- issabel-admin-passwords stores the web admin password as
  acl_user.password_hash (PBKDF2-HMAC-SHA256, issabel-framework 5.0.0-14
  format; adds the column when missing) and keeps md5_password only when
  admin is a portknock user.

* Wed Nov 18 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-3
- issabel-admin-passwords reads /tmp/ipbx.lang only when it is a root-owned
  regular file nobody else can write.
