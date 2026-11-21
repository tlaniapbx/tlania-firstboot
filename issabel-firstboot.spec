%define modname firstboot

%if 0%{?rhel} == 7
 %define dist .el7
%endif

Summary: Issabel First Boot Setup
Name:    issabel-firstboot
Version: 5.0.0
Release: 7
License: GPL-3.0-or-later
Group:   Applications/System
Source0: issabel-%{modname}-%{version}.tar.gz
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
Requires: issabel-config_helpers

Requires(post): chkconfig, coreutils
Obsoletes: elastix-firstboot
Provides: elastix-firstboot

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

mkdir -p $RPM_BUILD_ROOT/etc/init.d/
mkdir -p $RPM_BUILD_ROOT/var/spool/issabel-mysqldbscripts/
mkdir -p $RPM_BUILD_ROOT/usr/share/issabel-firstboot/
mkdir -p $RPM_BUILD_ROOT/usr/bin/
mkdir -p $RPM_BUILD_ROOT/usr/sbin/
mkdir -p $RPM_BUILD_ROOT/usr/local/sbin/
cp issabel-firstboot $RPM_BUILD_ROOT/etc/init.d/
cp change-passwords issabel-admin-passwords $RPM_BUILD_ROOT/usr/bin/
cp generate_self_signed.sh $RPM_BUILD_ROOT/usr/local/sbin
mv compat-dbscripts/ $RPM_BUILD_ROOT/usr/share/issabel-firstboot/

%post

if [ -d /etc/systemd ] ; then
    cat > /usr/lib/systemd/system/issabel-firstboot.service <<'ISSABELFIRSTBOOT'
[Unit]
Description=issabel-firstboot.service
# Los diálogos se ejecutan en tty1 antes de su prompt de login (como initial-setup). Un
# "chvt 2" hacía que logind iniciara un getty en tty2 cuyo vhangup mataba este
# servicio con SIGHUP antes de mostrar cualquier diálogo.
After=mariadb.service
After=asterisk.service
Before=getty@tty1.service

[Service]
Type=oneshot
ExecStart=/bin/bash -c "dmesg -D; /usr/bin/issabel-admin-passwords --init; rc=$?; dmesg -E; exit $rc"
ExecReload=/bin/kill -HUP $MAINPID
RemainAfterExit=no
WorkingDirectory=/
Environment=TERM=linux
StandardInput=tty
StandardOutput=tty
TTYPath=/dev/tty1
TTYReset=yes
TTYVHangup=yes

[Install]
WantedBy=default.target
ISSABELFIRSTBOOT
    systemctl enable issabel-firstboot.service

    cat > /usr/lib/systemd/system/amportal-reload.service <<'AMPORTALRELOAD'
[Unit]
Description=amportal-reload.service
After=asterisk.service

[Service]
Type=oneshot
ExecStart=/usr/sbin/amportal a r
RemainAfterExit=no
WorkingDirectory=/

[Install]
WantedBy=default.target

AMPORTALRELOAD
    systemctl enable amportal-reload.service
else
    chkconfig --del issabel-firstboot
    chkconfig --add issabel-firstboot
    chkconfig --level 2345 issabel-firstboot on
fi

# Los siguientes scripts se colocan en el directorio spool si la base de datos
# correspondiente no existe. Esto es solo temporal y debe eliminarse cuando el
# paquete correspondiente lo haga por sí mismo.
if [ ! -d /var/lib/mysql/asteriskcdrdb ] ; then
	cp /usr/share/issabel-firstboot/compat-dbscripts/02-asteriskuser-password.sql /var/spool/issabel-mysqldbscripts/
fi

# Si se está instalando, el sistema podría tener mysql en ejecución (actualizando desde un RC).
# La contraseña por defecto se escribe en el archivo de configuración.
if [ $1 -eq 1 ] ; then
	if [ -e /var/lib/mysql/mysql ] ; then
		if [ ! -e /etc/issabel.conf ] ; then
			echo "Installing in active system - creating empty /etc/issabel.conf"
                        touch /etc/issabel.conf
			#echo "mysqlrootpwd=iSsAbEl.2o17" >> /etc/issabel.conf
		fi
                if [ -f /etc/issabel.conf  ] ; then
                        grep 'cyrususerpwd' /etc/issabel.conf &> /dev/null
                        res=$?
                        if [ $res != 0 ] ; then
                            echo "cyrususerpwd=issabel" >> /etc/issabel.conf
                        fi
                fi

	fi
fi

# Si se está actualizando y no existe /etc/issabel.conf , se genera un archivo por defecto con
# la contraseña heredada para que los módulos nuevos sigan funcionando.
if [ $1 -eq 2 ] ; then
	if [ ! -e /etc/issabel.conf ] ; then
		echo "Updating in active system -  creating empty /etc/issabel.conf"
                touch /etc/issabel.conf
		#echo "mysqlrootpwd=iSsAbEl.2o17" >> /etc/issabel.conf
	fi
	if [ -f /etc/issabel.conf  ] ; then
		grep 'cyrususerpwd' /etc/issabel.conf &> /dev/null
		res=$?
		if [ $res != 0 ] ; then
		    echo "cyrususerpwd=issabel" >> /etc/issabel.conf
		fi
	fi
fi

# Si se está actualizando, asegurar que issabel-firstboot se ejecute ahora al apagar
if [ $1 -eq 2 ] ; then
    touch /var/lock/subsys/issabel-firstboot
fi

%posttrans
# Sistemas ya instalados: borrar la cuenta root@'%' que creaban las versiones anteriores
# (mismo hash que root@localhost). Solo con MariaDB activo; nunca bloquea la transacción.
if systemctl -q is-active mariadb 2>/dev/null; then
    /usr/bin/issabel-admin-passwords --drop-implicit-remote-root || :
fi

%clean
rm -rf $RPM_BUILD_ROOT

%files
%defattr(-, root, root)
%attr(755, root, root) /etc/init.d/*
%dir %{_localstatedir}/spool/issabel-mysqldbscripts/
/usr/share/issabel-firstboot/compat-dbscripts/02-asteriskuser-password.sql
/usr/bin/change-passwords
/usr/bin/issabel-admin-passwords
%attr(755, root, root) /usr/local/sbin/generate_self_signed.sh

%changelog
* Sat Nov 21 2026 Evert Daniel Romero Garrido <taniapbx@gmail.com> - 5.0.0-7
- issabel-admin-passwords sets the MariaDB root password for root@localhost
  only: the host-less GRANT created root@'%' (root accepted from any host).
  The implicit root@'%' (same hash as root@localhost) is dropped when the
  password changes and by %posttrans on installed systems
  (--drop-implicit-remote-root); a root@'%' with its own password is kept.
- First boot no longer shows the Issabel Patreon dialog (and its fake disk
  erase gauge); issabel-patreon is removed.
- License tag in SPDX form (GPL-3.0-or-later), matching the license texts and source headers (license text file added).
- The deferred install_amp (/installamp) removes its marker only after a
  successful run (a failure is retried on the next boot), gets the MariaDB
  root password in IPBX_INSTALL_DBPASS when it is already set, and logs to
  /var/log/install_issabelPBX.log instead of a fixed /tmp file; --cli init
  runs it and creates the self-signed certificate like --init.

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
