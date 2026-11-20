%define modname firstboot

%if 0%{?rhel} == 7
 %define dist .el7
%endif

Summary: Issabel First Boot Setup
Name:    issabel-firstboot
Version: 5.0.0
Release: 6
License: GPL
Group:   Applications/System
Source0: issabel-%{modname}-%{version}.tar.gz
BuildRoot: %{_tmppath}/%{modname}-%{version}-root
BuildArch: noarch
#%if 0%{?el7}
#Requires: mysql, mysql-server, dialog
#%else
# MariaDB 11.x streams (e.g. mariadb11.8 on EL10) don't provide the plain
# mariadb/mariadb-server names: require the client binary and the server capability.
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
cp issabel-patreon $RPM_BUILD_ROOT/usr/bin/
cp generate_self_signed.sh $RPM_BUILD_ROOT/usr/local/sbin
mv compat-dbscripts/ $RPM_BUILD_ROOT/usr/share/issabel-firstboot/

%post

if [ -d /etc/systemd ] ; then
    cat > /usr/lib/systemd/system/issabel-firstboot.service <<'ISSABELFIRSTBOOT'
[Unit]
Description=issabel-firstboot.service
# The dialogs run on tty1 before its login prompt (like initial-setup). A
# "chvt 2" made logind start a getty on tty2 whose vhangup killed this
# service with SIGHUP before any dialog showed.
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

# The following scripts are placed in the spool directory if the corresponding
# database does not exist. This is only temporary and should be removed when the
# corresponding package does this by itself.
if [ ! -d /var/lib/mysql/asteriskcdrdb ] ; then
	cp /usr/share/issabel-firstboot/compat-dbscripts/02-asteriskuser-password.sql /var/spool/issabel-mysqldbscripts/
fi

# If installing, the system might have mysql running (upgrading from a RC).
# The default password is written to the configuration file.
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

# If updating, and there is no /etc/issabel.conf , a default file is generated with
# legacy password so new modules continue to work.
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

# If updating, ensure issabel-firstboot now runs at shutdown
if [ $1 -eq 2 ] ; then
    touch /var/lock/subsys/issabel-firstboot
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
/usr/bin/issabel-patreon
%attr(755, root, root) /usr/local/sbin/generate_self_signed.sh

%changelog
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
