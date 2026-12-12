<?php
/*
 * Tlania PBX
 * Open Source IP Telephony and Unified Communications
 * https://github.com/tlaniapbx
 * Based on Issabel 5
 *
 * Copyright (C) 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; either version 2 of the License, or
 * (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * SPDX-FileCopyrightText: 2026 Evert Daniel Romero Garrido <tlaniapbx@gmail.com>
 * SPDX-License-Identifier: GPL-2.0-or-later
 */
/*
 * Pruebas de comportamiento de tlania-admin-passwords:
 *  - el modo --cli informa el estado en stdout y nunca ejecuta dialog(1);
 *  - los scripts de MariaDB van al cliente "mariadb" cuando está presente (con alternativa
 *    a "mysql"), con la contraseña de root en MYSQL_PWD y nunca en argv;
 *  - manager.conf (y todo otro archivo reescrito) se reemplaza atómicamente:
 *    archivo temporal en el mismo directorio + rename(), modo y propietario conservados.
 *
 * Ejecutar: php tests/admin_passwords_test.php
 * Capa de plataforma: el script carga /usr/share/tlania/libs/TlaniaPlatform.class.php;
 * aquí esa ruta se sustituye por el checkout hermano ../tlania-config_helpers (o
 * TLANIA_CONFIG_HELPERS) y los valores se inyectan con $GLOBALS['TLANIA_PLATFORM'].
 * Opcional: ADMIN_PASSWORDS=/path/to/tlania-admin-passwords para probar otra
 * copia (una copia antigua sin la protección TLANIA_HELPER_NO_MAIN se carga
 * función por función para que sus fallos aparezcan como líneas FAIL).
 * Imprime PASS/FAIL por verificación y termina con 1 cuando alguna falla. El estado temporal
 * vive en un directorio privado bajo el directorio temporal del sistema (respeta
 * TMPDIR); se elimina si hay éxito y se conserva (con la ruta impresa) si hay fallo.
 */

error_reporting(E_ALL);
ini_set('display_errors', 'stderr');

define('TLANIA_HELPER_NO_MAIN', TRUE);

$REPO = dirname(__DIR__);
$SCRIPT = getenv('ADMIN_PASSWORDS') ?: "$REPO/tlania-admin-passwords";
$failures = 0;

function check($bCondition, $sLabel)
{
    global $failures;
    if ($bCondition) {
        print "PASS: $sLabel\n";
    } else {
        print "FAIL: $sLabel\n";
        $failures++;
    }
}

function make_scratch()
{
    $base = sys_get_temp_dir();
    for ($i = 0; $i < 10; $i++) {
        $d = $base.'/tlania-admin-passwords-test.'.bin2hex(random_bytes(6));
        if (@mkdir($d, 0700)) return $d;
    }
    fwrite(STDERR, "cannot create scratch directory\n");
    exit(1);
}

function rm_tree($d)
{
    if (is_link($d) || is_file($d)) { unlink($d); return; }
    if (!is_dir($d)) return;
    @chmod($d, 0700);
    foreach (scandir($d) as $e) {
        if ($e == '.' || $e == '..') continue;
        rm_tree("$d/$e");
    }
    rmdir($d);
}

// Stub de shell que registra su argv, MYSQL_PWD y stdin, y luego tiene éxito.
function write_stub($sPath, $sLog)
{
    file_put_contents($sPath,
        "#!/bin/sh\n"
        ."printf 'ARGV %s\\n' \"\$0 \$*\" >> ".escapeshellarg($sLog)."\n"
        ."printf 'PWD %s\\n' \"\$MYSQL_PWD\" >> ".escapeshellarg($sLog)."\n"
        ."/usr/bin/cat >> ".escapeshellarg($sLog.'.stdin')."\n"
        ."exit 0\n");
    chmod($sPath, 0755);
}

function read_log($sLog)
{
    return file_exists($sLog) ? file_get_contents($sLog) : '';
}

function leftover_temp_files($sDir)
{
    return array_values(array_filter(scandir($sDir),
        function ($e) { return substr($e, -4) == '.tmp'; }));
}

// ---------------------------------------------------------------- load
$CFG = getenv('TLANIA_CONFIG_HELPERS') ?: dirname($REPO).'/tlania-config_helpers';
$LAYER_CLASS = "$CFG/platform/TlaniaPlatform.class.php";
$LAYER_DEBIAN = "$CFG/platform/platform.d/debian13.conf";
$LAYER_EL10 = "$CFG/tests/fixtures/platform.d/test-el10.conf";
if (!is_file($LAYER_CLASS) || !is_file($LAYER_DEBIAN) || !is_file($LAYER_EL10)) {
    print "FAIL: the platform layer is not at $CFG (clone tlania-config_helpers next to this repository or set TLANIA_CONFIG_HELPERS)\n";
    exit(1);
}
$src = file_get_contents($SCRIPT);
if ($src === FALSE) { fwrite(STDERR, "cannot read $SCRIPT\n"); exit(1); }
$src = preg_replace('/^#![^\n]*\n/', '', $src);
// Entorno aislado: la ruta de la clase, propiedad de root en un sistema instalado -> el checkout hermano
$src = str_replace('/usr/share/tlania/libs/TlaniaPlatform.class.php', $LAYER_CLASS, $src);
if (strpos($src, 'TLANIA_HELPER_NO_MAIN') !== FALSE) {
    eval('?>'.$src);
} else {
    // Copia antigua: sin protección main. Cargar solo las definiciones de funciones.
    $pos = strpos($src, "\nfunction ");
    $body = substr($src, $pos);
    $body = preg_replace('/\?>\s*$/', '', $body);
    define('BACKTITLE', 'Tlania password configuration');
    define('REGEXP_VALID_PASSWORD', '/^([a-zA-Z0-9 .@=_!-]+)$/');
    eval($body);
}

// ---------------------------------------------------------------- weak password warning
// Ventana «Warning» de contraseña débil: el motivo de cracklib-check ya traducido puede terminar en
// punto («Está basada en una palabra del diccionario escrita al revés.»); no se agrega un segundo punto.
if (function_exists('weak_password_warning')) {
    $sWarn = weak_password_warning('Está basada en una palabra del diccionario escrita al revés.');
    check($sWarn === 'Password Check: Está basada en una palabra del diccionario escrita al revés. Continue anyway?',
        'weak password warning: a reason that already ends in a period gets no second period');
    $sWarn = weak_password_warning('it is based on a dictionary word');
    check($sWarn === 'Password Check: it is based on a dictionary word. Continue anyway?',
        'weak password warning: a reason without a final period still gets one');
} else {
    check(FALSE, 'weak password warning: weak_password_warning() is defined');
}
$webBody = preg_match('/function tlania_prompt_web_passwd\(\$bRestart\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
check(preg_match('/dialog_yesno\(\s*\'Warning\',\s*weak_password_warning\(/', $webBody) === 1,
    'weak password warning: the admin password prompt builds its Warning text with weak_password_warning()');

$scratch = make_scratch();
$bin = "$scratch/bin";
$binMysqlOnly = "$scratch/bin-mysql-only";
$spool = "$scratch/spool";
$etc = "$scratch/etc";
foreach (array($bin, $binMysqlOnly, $spool, $etc) as $d) mkdir($d, 0700);

$PASSWD_PATH = array("$etc/tlania.conf");
$GLOBALS['PASSWD_PATH'] = $PASSWD_PATH;
$GLOBALS['g_mysql_running'] = TRUE;     // nunca tocar systemctl
$ROOTPW = 'Root.Secret_pw-42';
file_put_contents("$etc/tlania.conf", "mysqlrootpwd=$ROOTPW\n");

write_stub("$bin/mariadb", "$scratch/mariadb.log");
write_stub("$bin/mysql", "$scratch/mysql.log");
write_stub("$bin/dialog", "$scratch/dialog.log");
write_stub("$binMysqlOnly/mysql", "$scratch/mysql-only.log");
$oldPath = getenv('PATH');
putenv("PATH=$bin");
// --cli init aplica el idioma; nunca el tlania-change-language real de esta máquina
write_stub("$scratch/change-language-stub", "$scratch/change-language-stub.log");
$GLOBALS['g_language'] = array('lang_file' => "$scratch/ipbx.lang",
    'change_language' => "$scratch/change-language-stub");
// el bloqueo del spool (el de tlania-module-sync), el marcador de reintento y la consola permanecen en el directorio temporal
$GLOBALS['g_spool'] = array('dir' => $spool, 'lock' => "$scratch/modules/.lock", 'lock_wait' => 2,
    'pending' => "$scratch/spool-pending", 'console' => "$scratch/console.log");

// ------------------------------------------- 1+2: --cli y el cliente SQL
$GLOBALS['g_cli_mode'] = TRUE;
$sql = "UPDATE t SET x = 1;\n";
file_put_contents("$spool/01-test.sql", $sql);

ob_start();
$ret = apply_updatesql($spool);
$out = ob_get_clean();

check($ret === TRUE, 'apply_updatesql succeeds with a stub client');
check(strpos($out, "Applying MariaDB script $spool/01-test.sql ...") !== FALSE,
    '--cli prints the status message on stdout');
ob_start();
dialog_infobox('Status', 'Restarting amportal...', 7, 70);
dialog_infobox('Status', 'The password for MariaDB and Cyrus admin were successfully changed!', 7, 70);
$out .= ob_get_clean();
check(strpos($out, "Restarting amportal...\n") !== FALSE
    && strpos($out, "successfully changed!\n") !== FALSE,
    '--cli status boxes (restart, password changed) print plain lines');
check(strpos($out, '--infobox') === FALSE && read_log("$scratch/dialog.log") === '',
    '--cli never runs dialog');

$mariadbLog = read_log("$scratch/mariadb.log");
check($mariadbLog !== '', 'the mariadb client runs the SQL script');
check(read_log("$scratch/mysql.log") === '', 'the deprecated mysql alias is not used when mariadb exists');
check(strpos($mariadbLog, "ARGV $bin/mariadb -u root\n") !== FALSE,
    'client argv is exactly "-u root"');
$argvLines = implode("\n", preg_grep('/^ARGV /', explode("\n", $mariadbLog)));
check($argvLines !== '' && strpos($argvLines, $ROOTPW) === FALSE,
    'the root password never appears in argv');
check(strpos($mariadbLog, "PWD $ROOTPW\n") !== FALSE,
    'the root password reaches the client through MYSQL_PWD');
check(read_log("$scratch/mariadb.log.stdin") === $sql, 'the script is fed on stdin');
check(!file_exists("$spool/01-test.sql"), 'an applied script is removed from the spool');
check(getenv('MYSQL_PWD') === FALSE, 'MYSQL_PWD does not leak into the script environment');

// alternativa a mysql cuando mariadb no está instalado
putenv("PATH=$binMysqlOnly");
$ok = function_exists('find_mysql_client') && find_mysql_client() === "$binMysqlOnly/mysql";
check($ok, 'falls back to mysql when mariadb is absent');
if (function_exists('run_mysql_script')) {
    file_put_contents("$spool/02.sql", "SELECT 1;\n");
    $ok = run_mysql_script("$spool/02.sql", $ROOTPW);
    $log = read_log("$scratch/mysql-only.log");
    check($ok && strpos($log, "ARGV $binMysqlOnly/mysql -u root\n") !== FALSE
        && strpos($log, "PWD $ROOTPW\n") !== FALSE,
        'mysql fallback gets the same argv and MYSQL_PWD');
} else {
    check(FALSE, 'mysql fallback gets the same argv and MYSQL_PWD');
}
putenv("PATH=$oldPath");

// ------------------------------------------- 3: escrituras atómicas de manager.conf
$mgr = "$etc/manager.conf";
file_put_contents($mgr,
    "[general]\nenabled = yes\nsecret = general\n\n"
    ."[admin]\nsecret = OldSecret\nread = all\n\n"
    ."[other]\nsecret = keep\n");
chmod($mgr, 0640);
$inodeBefore = fileinode($mgr);
$GLOBALS['ami_manager_conf_changed'] = FALSE;
$ok = function_exists('apply_file_updates')
    && apply_file_updates(array(array($mgr, array('custom', 'change_ami_password'))), 'New.Pw_1');
clearstatcache();
check($ok, 'manager.conf password change succeeds');
check(file_get_contents($mgr) ===
    "[general]\nenabled = yes\nsecret = general\n\n"
    ."[admin]\nsecret = New.Pw_1\nread = all\n\n"
    ."[other]\nsecret = keep\n",
    'only the [admin] secret changes in manager.conf');
check(fileinode($mgr) !== $inodeBefore, 'manager.conf is replaced by rename (new inode)');
check((fileperms($mgr) & 07777) === 0640, 'manager.conf keeps its mode 0640');
check(fileowner($mgr) === posix_geteuid(), 'manager.conf keeps its owner');
check(leftover_temp_files($etc) === array(), 'no temporary file is left behind');
check(!empty($GLOBALS['ami_manager_conf_changed']), 'the manager reload flag is raised');

// reemplazo de marcadores de primer arranque
$mgr2 = "$etc/manager-firstboot.conf";
file_put_contents($mgr2, "[admin]\nsecret = AMPMGRPASS\n");
chmod($mgr2, 0640);
$inodeBefore = fileinode($mgr2);
$ok = function_exists('set_manager_conf_ami_password')
    && set_manager_conf_ami_password($mgr2, 'a&b/c\\d');
clearstatcache();
check($ok && file_get_contents($mgr2) === "[admin]\nsecret = a&b/c\\d\n",
    'first boot replaces AMPMGRPASS literally');
check(fileinode($mgr2) !== $inodeBefore && (fileperms($mgr2) & 07777) === 0640,
    'first boot manager.conf write is atomic and keeps mode');

// las actualizaciones guiadas por regexp (estilo amportal.conf) también pasan por rename
$amp = "$etc/amportal.conf";
file_put_contents($amp, "AMPDBUSER=root\nAMPMGRPASS=old\nX=1\n");
$inodeBefore = fileinode($amp);
$ok = function_exists('apply_file_updates')
    && apply_file_updates(array(array($amp, 'AMPMGRPASS=', 'AMPMGRPASS=new')), 'new');
clearstatcache();
check($ok && file_get_contents($amp) === "AMPDBUSER=root\nAMPMGRPASS=new\nX=1\n"
    && fileinode($amp) !== $inodeBefore, 'regexp file update is atomic');

// /etc/tlania.conf se crea 0600 desde el inicio; un symlink se conserva
if (function_exists('atomic_write_file')) {
    $new = "$etc/new.conf";
    $ok = atomic_write_file($new, "k=v\n", 0600);
    clearstatcache();
    check($ok && (fileperms($new) & 07777) === 0600 && file_get_contents($new) === "k=v\n",
        'a new file gets the requested mode');

    $target = "$etc/target.conf";
    file_put_contents($target, "old\n");
    symlink($target, "$etc/link.conf");
    $ok = atomic_write_file("$etc/link.conf", "new\n");
    clearstatcache();
    check($ok && is_link("$etc/link.conf") && file_get_contents($target) === "new\n",
        'writing through a symlink replaces the target and keeps the link');

    if (posix_geteuid() != 0) {
        $ro = "$scratch/ro";
        mkdir($ro, 0700);
        file_put_contents("$ro/f.conf", "orig\n");
        chmod($ro, 0500);
        $ok = @atomic_write_file("$ro/f.conf", "new\n");
        check($ok === FALSE && file_get_contents("$ro/f.conf") === "orig\n",
            'a failed write reports FALSE and leaves the file intact');
        chmod($ro, 0700);
    }
} else {
    check(FALSE, 'atomic_write_file exists');
}

// ------------------------------------- contraseña de administración web en acl.db
// password_hash = pbkdf2_sha256$600000$<32 hex salt>$<64 hex PBKDF2-HMAC-SHA256>
// (mismo contrato que paloACL::hashPassword en tlania-framework); md5_password
// solo se conserva cuando admin es un usuario portknock (iptables.db portknock_user_auth).
function apply_sqlite_items($items)
{
    // igual que hace phase2_cond_updates() para los destinos 'sqlite'
    foreach ($items as $it) {
        $db = new PDO('sqlite:'.$it[0]);
        $db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
        $db->prepare($it[1])->execute($it[2]);
    }
}
function acl_admin_row($f)
{
    $db = new PDO("sqlite:$f");
    return $db->query("SELECT * FROM acl_user WHERE name = 'admin'")->fetch(PDO::FETCH_ASSOC);
}
function verify_web_hash($pw, $v)
{
    if (!preg_match('/^pbkdf2_sha256\$600000\$([0-9a-f]{32})\$([0-9a-f]{64})$/', (string)$v, $m)) return FALSE;
    return hash_equals($m[2], hash_pbkdf2('sha256', $pw, $m[1], 600000, 64, FALSE));
}
$haveFn = function_exists('acl_admin_password_updates');
check($haveFn, 'acl_admin_password_updates() exists');
if ($haveFn) {
    $updates = phase1_mkarray_updates_passwd('x', 'Web.Pass_1');
    check(isset($updates['Tlania admin password']['sqlite'])
        && strpos(json_encode($updates['Tlania admin password']['sqlite']), 'password_hash') !== FALSE,
        'phase1 admin password item writes password_hash');

    $old = "$scratch/acl-old.db";
    $pdo = new PDO("sqlite:$old");
    $pdo->exec('CREATE TABLE acl_user (id INTEGER PRIMARY KEY, name varchar(50), description varchar(180), md5_password varchar(50), extension varchar(20))');
    $pdo->exec("INSERT INTO acl_user VALUES (1, 'admin', NULL, '".md5('palosanto')."', NULL)");
    $pdo = NULL;
    apply_sqlite_items(acl_admin_password_updates('Web.Pass_1', $old, "$scratch/no-iptables.db"));
    $r = acl_admin_row($old);
    check(is_array($r) && verify_web_hash('Web.Pass_1', $r['password_hash']),
        'acl.db without the column: column added and password_hash per contract');
    check(is_array($r) && $r['md5_password'] === '', 'admin not a portknock user: md5_password cleared');
    check(!file_exists("$scratch/no-iptables.db"), 'missing iptables.db is not created');

    $pk = "$scratch/iptables.db";
    $pdo = new PDO("sqlite:$pk");
    $pdo->exec('CREATE TABLE portknock_user_auth (id integer PRIMARY KEY, id_user integer NOT NULL, id_port integer NOT NULL)');
    $pdo->exec('INSERT INTO portknock_user_auth VALUES (1, 1, 1)');
    $pdo = NULL;
    apply_sqlite_items(acl_admin_password_updates('Second.Pass', $old, $pk));
    $r = acl_admin_row($old);
    check(verify_web_hash('Second.Pass', $r['password_hash']), 'acl.db with the column: password_hash updated');
    check($r['md5_password'] === md5('Second.Pass'), 'admin is a portknock user: md5_password = md5(password)');
}

// ------------------------------------- bases SQLite: nunca se crean (el script corre como root)
// acl.db e iptables.db pertenecen a asterisk en /var/www/db; una ausente no se crea (quedaría
// vacía y propiedad de root) y un symlink no se sigue.
$target = "$scratch/acl-target.db";
if ($haveFn) {
    copy($old, $target);
    symlink($target, "$scratch/acl-link.db");
}
class FakeMysqlSth
{
    public function execute($a = NULL) { return TRUE; }
    public function fetchAll($m = NULL, $c = NULL) { return array(); }
    public function fetch($m = NULL) { return array('N' => 1); }
    public function closeCursor() { return TRUE; }
}
class FakeMysql
{
    public function prepare($q) { return new FakeMysqlSth(); }
    public function exec($q) { return 0; }
}
if (!function_exists('phase2_cond_updates')) {
    check(FALSE, 'phase2_cond_updates() exists');
} else {
    $GLOBALS['g_cli_mode'] = TRUE;
    $nocreate = function ($path) {
        $up = array('t' => array('sqlite' => array(array($path, 'UPDATE acl_user SET md5_password = ?', array('x'))),
            'mysql' => NULL, 'file' => NULL));
        ob_start();
        $ok = @phase2_cond_updates($up, new FakeMysql(), 'pw');
        ob_end_clean();
        return $ok;
    };
    $gone = "$scratch/gone.db";
    $ok = $nocreate($gone);
    clearstatcache();
    check($ok === FALSE && !file_exists($gone), 'phase2: a missing sqlite database fails and is not created');
    $before = md5_file($target);
    $ok = $nocreate("$scratch/acl-link.db");
    check($ok === FALSE && md5_file($target) === $before, 'phase2: a symlinked sqlite database is not followed');
    $ok = $nocreate($old);
    $r = acl_admin_row($old);
    check($ok === TRUE && $r['md5_password'] === 'x', 'phase2: an existing sqlite database is updated');
    // acl.db ausente o symlink: la actualización de la contraseña web falla con claridad (el paso
    // web se reintenta) en lugar de crear la base o darse por hecha
    if ($haveFn) {
        $missing = "$scratch/missing-acl.db";
        $up = array('t' => array('sqlite' => acl_admin_password_updates('Web.Pass_1', $missing, "$scratch/no-iptables.db"),
            'mysql' => NULL, 'file' => NULL));
        ob_start();
        $ok = @phase2_cond_updates($up, new FakeMysql(), 'pw');
        ob_end_clean();
        clearstatcache();
        check($ok === FALSE && !file_exists($missing), 'missing acl.db: web password update fails, acl.db not created');
        $up = array('t' => array('sqlite' => acl_admin_password_updates('Web.Pass_1', "$scratch/acl-link.db", "$scratch/no-iptables.db"),
            'mysql' => NULL, 'file' => NULL));
        ob_start();
        $ok = @phase2_cond_updates($up, new FakeMysql(), 'pw');
        ob_end_clean();
        check($ok === FALSE && md5_file($target) === $before, 'symlinked acl.db: web password update fails, target untouched');
    }
    $GLOBALS['g_cli_mode'] = FALSE;
}

// ------------------------------------- contraseñas de --cli desde el entorno
// --cli init|change toman las contraseñas de TLANIA_MARIADB_PASSWORD y
// TLANIA_ADMIN_PASSWORD cuando no se pasan como argumentos (argv se muestra en ps)
if (!function_exists('cli_password_args')) {
    check(FALSE, 'cli_password_args() exists');
} else {
    putenv('TLANIA_MARIADB_PASSWORD=Env.Maria1');
    putenv('TLANIA_ADMIN_PASSWORD=Env.Admin1');
    check(cli_password_args(array('init')) === array('init', 'Env.Maria1', 'Env.Admin1'),
        '--cli init without arguments reads both passwords from the environment');
    check(cli_password_args(array('change', 'Arg.Maria1', 'Arg.Admin1')) === array('change', 'Arg.Maria1', 'Arg.Admin1'),
        'arguments still take precedence over the environment');
    putenv('TLANIA_MARIADB_PASSWORD');
    putenv('TLANIA_ADMIN_PASSWORD');
    check(cli_password_args(array('init')) === array('init'),
        'without arguments or environment nothing is filled in (validation reports it)');
}

// ------------------------- MariaDB root: nunca crear root@'%'
// Un GRANT sin host crea root@'%'; la contraseña de root solo debe asignarse
// a root@localhost, y el root@'%' que las versiones anteriores creaban implícitamente
// (con el mismo hash de contraseña que root@localhost) se elimina.
class FakeRootDb
{
    public $execs = array();
    public $implicitRemote;
    function __construct($implicitRemote) { $this->implicitRemote = $implicitRemote; }
    function quote($s) { return "'".str_replace("'", "''", $s)."'"; }
    function exec($q) { $this->execs[] = $q; return 0; }
    function query($q)
    {
        $this->execs[] = $q;
        $n = $this->implicitRemote ? 1 : 0;
        return new class($n) {
            private $n;
            function __construct($n) { $this->n = $n; }
            function fetchColumn() { return $this->n; }
        };
    }
}
check(function_exists('apply_mysql_root_password'), 'apply_mysql_root_password() exists');
if (function_exists('apply_mysql_root_password')) {
    $db = new FakeRootDb(TRUE);
    check(apply_mysql_root_password($db, 'New.Root_pw1') === TRUE, 'root password statements succeed');
    $grants = array_values(array_filter($db->execs, function ($q) { return preg_match('/^(GRANT|ALTER USER)/i', $q); }));
    // GRANT ... IDENTIFIED BY elimina unix_socket de root@localhost en trixie
    // (debian-start, logrotate y la conexión de arranque sin contraseña se conectan mediante el socket)
    check($grants === array("ALTER USER root@localhost IDENTIFIED VIA unix_socket OR mysql_native_password"
        ." USING PASSWORD('New.Root_pw1')"),
        'only root@localhost gets the new password, keeping unix_socket authentication (ALTER USER ... VIA unix_socket OR ...)');
    check(count(array_filter($db->execs, function ($q) { return preg_match('/^GRANT/i', $q); })) == 0,
        'no GRANT on root (GRANT ... IDENTIFIED BY removes unix_socket; a GRANT without host creates root@\'%\')');
    $drop = array_keys(array_filter($db->execs, function ($q) { return $q === "DROP USER 'root'@'%'"; }));
    $check = array_keys(array_filter($db->execs, function ($q) { return stripos($q, 'SELECT') === 0; }));
    check(count($drop) == 1, "implicit root@'%' (same hash as root@localhost) is dropped");
    $firstGrant = array_search($grants[0] ?? '', $db->execs, TRUE);
    check($check && $firstGrant !== FALSE && $check[0] < $firstGrant,
        'the hash comparison runs before the password changes');

    $db = new FakeRootDb(FALSE);
    apply_mysql_root_password($db, 'New.Root_pw1');
    check(!in_array("DROP USER 'root'@'%'", $db->execs, TRUE),
        "a root@'%' with its own password (created by the admin) is kept");
    $db = new FakeRootDb(FALSE);
    apply_mysql_root_password($db, "it's.pw");
    check(in_array("ALTER USER root@localhost IDENTIFIED VIA unix_socket OR mysql_native_password USING PASSWORD('it''s.pw')",
        $db->execs, TRUE), 'the password goes through PDO::quote()');
}

// ------------------------------- directorio de módulos de Asterisk desde la capa de plataforma
// Antes: php_uname('m') forzaba /usr/lib64/asterisk/modules en x86_64 en ASTMODDIR y en ambos
// archivos asterisk.conf; Debian no tiene ese directorio (es /usr/lib/asterisk/modules).
check(function_exists('asterisk_module_dir'), 'asterisk_module_dir() exists');
if (function_exists('asterisk_module_dir')) {
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_DEBIAN;
    check(asterisk_module_dir() === '/usr/lib/asterisk/modules',
        'x86_64 writes dir.asterisk_modules (Debian data file: /usr/lib/asterisk/modules), not lib64');
    $GLOBALS['TLANIA_PLATFORM'] = array('dir.asterisk_modules' => '/opt/test/modules');
    check(asterisk_module_dir() === '/opt/test/modules', 'the injected platform value wins');
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_EL10; $GLOBALS['TLANIA_PLATFORM'] = array();
    check(asterisk_module_dir() === '/usr/lib64/asterisk/modules', 'EL10 data: same value as before on x86_64');
    $GLOBALS['TLANIA_PLATFORM'] = array('dir.asterisk_modules' => '');
    $err = fopen('php://memory', 'w+');
    check(asterisk_module_dir($err) === NULL, 'an empty layer value gives no directory (nothing written)');
    rewind($err);
    check(strpos(stream_get_contents($err), 'dir.asterisk_modules') !== FALSE, 'the missing key is named on stderr');
    unset($GLOBALS['TLANIA_PLATFORM'], $GLOBALS['TLANIA_PLATFORM_FILE']);
}
$fn = substr($src, strpos($src, 'function check_etc_tlania('), 4000);
$fn = substr($fn, 0, strpos($fn, "\n}\n"));   // hasta la llave de cierre de la función
check(strpos($fn, 'php_uname') === FALSE && strpos($fn, 'lib64') === FALSE && strpos($fn, 'asterisk_module_dir()') !== FALSE,
    'check_etc_tlania() takes $LIBDIR from asterisk_module_dir(), no php_uname() switch');

// ------------------------------- ruta y grupo de sasldb desde la capa de plataforma
check(function_exists('sasldb_candidates') && function_exists('sasldb_set_group'), 'sasldb_candidates() and sasldb_set_group() exist');
if (function_exists('sasldb_candidates') && function_exists('sasldb_set_group')) {
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_DEBIAN;
    check(sasldb_candidates() === array('/etc/sasldb2', '/etc/sasl2/sasldb2'),
        'sasldb: file.sasldb first (Debian /etc/sasldb2), then the old EL location');
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_EL10;
    check(sasldb_candidates() === array('/etc/sasl2/sasldb2', '/etc/sasldb2'),
        'sasldb with EL10 data: same candidates and order as before');
    $f = "$scratch/sasldb2"; file_put_contents($f, 'x'); chmod($f, 0666);
    // chgrp a un grupo de este proceso (no requiere root); el grupo necesita un nombre
    $mygroup = posix_getgrgid(posix_getegid());
    if ($mygroup === FALSE) {
        print "SKIP: sasldb group change: the effective gid ".posix_getegid()." has no group name here\n";
    } else {
        $GLOBALS['TLANIA_PLATFORM'] = array('file.sasldb' => $f, 'group.sasldb' => $mygroup['name']);
        sasldb_set_group(array($f, "$scratch/missing-sasldb2"));
        clearstatcache();
        check(filegroup($f) === posix_getegid() && (fileperms($f) & 0777) === 0640,
            'sasldb gets group.sasldb and mode 0640; a missing candidate is skipped');
    }
    $GLOBALS['TLANIA_PLATFORM'] = array('group.sasldb' => 'root');
    $l = "$scratch/sasldb-link"; symlink($f, $l); chmod($f, 0600);
    sasldb_set_group(array($l)); clearstatcache();
    check((fileperms($f) & 0777) === 0600, 'a symbolic link is not followed (previous behaviour kept)');
    $GLOBALS['TLANIA_PLATFORM'] = array('group.sasldb' => 'no-such-group-tlania');
    chmod($f, 0600); sasldb_set_group(array($f)); clearstatcache();
    check((fileperms($f) & 0777) === 0600, 'a missing group changes nothing (previous behaviour kept)');
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_DEBIAN;
    $GLOBALS['TLANIA_PLATFORM'] = array();
    check(sasldb_group() === 'sasl', 'Debian: sasldb group is sasl (S-MAIL: /etc/sasldb2 root:sasl)');
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_EL10;
    check(sasldb_group() === 'mail', 'EL10 data: sasldb group mail as before');
    unset($GLOBALS['TLANIA_PLATFORM'], $GLOBALS['TLANIA_PLATFORM_FILE']);
}
$fn = substr($src, strpos($src, 'function set_cyrus_password('), 2000);
$fn = substr($fn, 0, strpos($fn, "\n}\n"));
check(strpos($fn, 'sasldb_set_group(sasldb_candidates())') !== FALSE, 'set_cyrus_password() fixes the sasldb candidates of the layer');

// ------------------------------- asterisk.pem desde el host virtual SSL de la capa de plataforma
$rf = function_exists('writeAsteriskPEMfile') ? new ReflectionFunction('writeAsteriskPEMfile') : NULL;
check($rf && $rf->getNumberOfParameters() >= 2, 'writeAsteriskPEMfile($vhost, $keysDir) can be pointed at a fake root');
if ($rf && $rf->getNumberOfParameters() >= 2) {
    $tls = "$scratch/tls"; mkdir($tls, 0700);
    file_put_contents("$tls/c.crt", "CERT\n"); file_put_contents("$tls/k.key", "KEY\n"); file_put_contents("$tls/ch.crt", "CHAIN\n");
    // Debian layout: directives indented inside <VirtualHost *:443>, a commented chain line
    file_put_contents("$tls/default-ssl.conf", "<VirtualHost *:443>\n\tSSLEngine on\n"
        ."\tSSLCertificateFile      $tls/c.crt\n\tSSLCertificateKeyFile   $tls/k.key\n"
        ."\t#SSLCertificateChainFile $tls/ch.crt\n</VirtualHost>\n");
    $GLOBALS['TLANIA_PLATFORM'] = array('file.apache_ssl_vhost' => "$tls/default-ssl.conf");
    writeAsteriskPEMfile(NULL, "$scratch/keys");
    check(@file_get_contents("$scratch/keys/asterisk.pem") === "CERT\nKEY\n",
        'asterisk.pem from file.apache_ssl_vhost: certificate then key, commented lines ignored');
    check((fileperms("$scratch/keys") & 0777) === 0751, 'keys directory created with mode 0751 (previous behaviour kept)');
    // distribución de EL (ssl.conf de mod_ssl, directivas en la columna 0): se conserva el comportamiento anterior
    file_put_contents("$tls/ssl.conf", "<VirtualHost _default_:443>\nSSLCertificateFile $tls/c.crt\n"
        ."SSLCertificateKeyFile $tls/k.key\nSSLCertificateChainFile $tls/ch.crt\n</VirtualHost>\n");
    writeAsteriskPEMfile("$tls/ssl.conf", "$scratch/keys");
    check(@file_get_contents("$scratch/keys/asterisk.pem") === "CERT\nKEY\nCHAIN\n",
        'EL ssl.conf: every SSLCert* file in order, the file rewritten (not appended)');
    // se ejecuta en un proceso hijo: el mensaje va al STDERR real
    $errFile = "$scratch/pem.stderr";
    file_put_contents("$scratch/ap-copy.php", $src);
    $p = proc_open(array(PHP_BINARY, '-r', 'define("TLANIA_HELPER_NO_MAIN", TRUE); eval("?>".file_get_contents($argv[1]));'
        .' writeAsteriskPEMfile($argv[2], $argv[3]);', "$scratch/ap-copy.php", "$tls/missing.conf", "$scratch/keys"),
        array(1 => array('file', '/dev/null', 'w'), 2 => array('file', $errFile, 'w')), $pipes);
    proc_close($p);
    check(@file_get_contents("$scratch/keys/asterisk.pem") === '', 'no vhost file: asterisk.pem truncated (previous behaviour kept)');
    check(strpos((string)@file_get_contents($errFile), "$tls/missing.conf") !== FALSE,
        'no vhost file: the unreadable vhost is reported on stderr (as grep did before)');
    unset($GLOBALS['TLANIA_PLATFORM']);
}
check(strpos($src, '/etc/httpd/conf.d/ssl.conf') === FALSE, 'no /etc/httpd/conf.d/ssl.conf left in the script');
check(function_exists('drop_implicit_remote_root'), 'drop_implicit_remote_root() exists');
// MariaDB < 10.4 guarda los hashes mysql_native_password en Password (authentication_string está
// vacío): se compara el hash efectivo y nunca se hacen coincidir dos hashes vacíos; DROP USER simple
// (IF EXISTS solo existe desde MariaDB 10.1.3; el SELECT ya demostró que la cuenta existe).
$db = new FakeRootDb(TRUE); drop_implicit_remote_root($db); $sel = $db->execs[0];
check(strpos($sel, "COALESCE(NULLIF(r.authentication_string, ''), r.Password)") !== FALSE
    && strpos($sel, "COALESCE(NULLIF(l.authentication_string, ''), l.Password)") !== FALSE,
    'hash comparison uses authentication_string or Password (MariaDB < 10.4)');
check(strpos($sel, "<> ''") !== FALSE, 'two empty hashes never count as the same password');
if (function_exists('drop_implicit_remote_root')) {
    $db = new FakeRootDb(TRUE);
    check(drop_implicit_remote_root($db) === TRUE && in_array("DROP USER 'root'@'%'", $db->execs, TRUE),
        'drop_implicit_remote_root() drops the implicit account');
    $db = new FakeRootDb(FALSE);
    check(drop_implicit_remote_root($db) === FALSE && count($db->execs) == 1,
        'drop_implicit_remote_root() only reads when there is nothing to drop');
}
check(strpos(file_get_contents($SCRIPT), "'drop-implicit-remote-root'") !== FALSE,
    '--drop-implicit-remote-root option is declared (used by the upgrade scriptlet)');

// ------------------------- install_amp diferido por el paquete tlaniaPBX (/installamp)
// El primer arranque lo ejecuta; el marcador se elimina solo después de una ejecución exitosa (un fallo se reintenta
// en el siguiente arranque), la contraseña de root de MariaDB (cuando ya está asignada) viaja en el entorno.
if (!function_exists('action_installTlaniaPBX')) {
    check(FALSE, 'action_installTlaniaPBX() exists');
} else {
    $GLOBALS['g_cli_mode'] = TRUE;      // dialog_infobox imprime en lugar de ejecutar dialog(1)
    $marker = "$scratch/installamp"; $ampLog = "$scratch/amp.log"; $ampOut = "$scratch/install.log";
    $amp = "$scratch/install_amp"; $attempts = "$scratch/fb/installamp-attempts";
    // las rutas predeterminadas de la instalación diferida, nunca el /installamp real de esta máquina
    $s2p = "$scratch/sip2pjsip"; $s2pLog = "$scratch/s2p.log";
    $hooks = "$scratch/post-install-amp"; $hooksLog = "$scratch/hooks.log";
    // sustituto de systemctl: registra su argv y si los hooks ya se ejecutaron (orden de reinicio)
    $ctl = "$scratch/systemctl"; $ctlLog = "$scratch/ctl.log";
    $GLOBALS['g_installamp'] = array('marker' => $marker, 'install_amp' => $amp, 'log' => $ampOut,
        'attempts' => $attempts, 'max' => 3, 'sip2pjsip' => $s2p, 'post_install_amp' => $hooks,
        'systemctl' => $ctl);
    $GLOBALS['TLANIA_PLATFORM_FILE'] = $LAYER_DEBIAN;
    file_put_contents($ctl, "#!/bin/sh\nprintf 'CTL %s\\n' \"\$*\" >> ".escapeshellarg($ctlLog)."\n"
        ."[ -e ".escapeshellarg($hooksLog)." ] && echo after-hooks >> ".escapeshellarg($ctlLog)."\n"
        ."[ \"\${CTL_RC:-0}\" = 0 ] || echo 'Job for asterisk.service failed.' >&2\nexit \${CTL_RC:-0}\n");
    chmod($ctl, 0755);
    file_put_contents($s2p, "#!/bin/sh\nprintf 'S2P %s\\n' \"\$*\" >> ".escapeshellarg($s2pLog)."\nexit \${S2P_RC:-0}\n");
    chmod($s2p, 0755);
    // ejecutor post-install-amp de tlaniaPBX: registra su argv y si sip2pjsip ya se ejecutó
    file_put_contents($hooks, "#!/bin/sh\nprintf 'HOOKS %s\\n' \"\$*\" >> ".escapeshellarg($hooksLog)."\n"
        ."[ -e ".escapeshellarg($s2pLog)." ] && echo after-s2p >> ".escapeshellarg($hooksLog)."\n"
        ."echo hooks output\nexit \${HOOKS_RC:-0}\n");
    chmod($hooks, 0755);
    file_put_contents($amp, "#!/bin/sh\nprintf 'ARGV %s\\n' \"\$*\" >> ".escapeshellarg($ampLog)."\n"
        ."printf 'PASS %s\\n' \"\${IPBX_INSTALL_DBPASS-<unset>}\" >> ".escapeshellarg($ampLog)."\n"
        ."echo install_amp output\nexit \${AMP_RC:-0}\n");
    chmod($amp, 0755);
    @unlink("$etc/tlania.conf");
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($ampLog), 'no /installamp marker: install_amp is not run');
    touch($marker);
    file_put_contents("$etc/tlania.conf", "amiadminpwd=x\nmysqlrootpwd=Root.Pw-9\n");
    putenv('AMP_RC=0');
    ob_start(); $r = action_installTlaniaPBX('es', $marker, $amp, $ampOut); ob_end_clean();
    $l = read_log($ampLog);
    check($r === TRUE && !file_exists($marker), 'successful install_amp removes the marker');
    check(strpos($l, "ARGV --dbuser=root --installdb --scripted --language=es\n") !== FALSE,
        'install_amp --dbuser=root --installdb --scripted --language=<lang>');
    check(strpos($l, "PASS Root.Pw-9\n") !== FALSE && strpos($l, 'ARGV --dbuser=root --installdb --scripted --language=es') !== FALSE
        && strpos(preg_replace('/^PASS.*$/m', '', $l), 'Root.Pw') === FALSE,
        'MariaDB root password in IPBX_INSTALL_DBPASS, not in argv');
    check(strpos((string)@file_get_contents($ampOut), 'install_amp output') !== FALSE, 'install_amp output kept in its log');
    // los dispositivos chan_sip almacenados también se convierten después de un install_amp diferido (ruta de %posttrans)
    check(read_log($s2pLog) === "S2P --upgrade\n", 'after a successful deferred install_amp: sip2pjsip --upgrade runs once');
    // los hooks post-install-amp de tlaniaPBX (archivo SSO de tlania-pbx) se ejecutan como root después de él
    check(read_log($hooksLog) === "HOOKS \nafter-s2p\n",
        'after a successful deferred install_amp: post-install-amp runs once, without arguments, after sip2pjsip');
    check(strpos((string)@file_get_contents($ampOut), 'hooks output') !== FALSE, 'post-install-amp output kept in the install log');
    // tlania-asterisk no distribuye /etc/asterisk, así que Asterisk se ejecutaba sin configuración hasta que
    // install_amp la escribía: un reinicio (no una recarga) de unit.asterisk una vez ejecutados los hooks
    check(read_log($ctlLog) === "CTL restart asterisk.service\nafter-hooks\n",
        'after a successful deferred install_amp: Asterisk restarted (platform unit asterisk.service) after the hooks');
    // un reinicio fallido se informa (registro de instalación y salida), la instalación diferida se da por hecha
    @unlink($ctlLog); touch($marker); putenv('CTL_RC=1');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); $o = ob_get_clean(); putenv('CTL_RC');
    check($r === TRUE && !file_exists($marker) && strpos($o, 'asterisk.service') !== FALSE
        && strpos((string)@file_get_contents($ampOut), 'Job for asterisk.service failed.') !== FALSE,
        'a failed Asterisk restart is reported with the unit name and its output in the install log');
    @unlink($ampLog); @unlink($s2pLog); @unlink($hooksLog); @unlink($ctlLog); touch($marker); putenv('AMP_RC=1');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check(!file_exists($ctlLog), 'failed install_amp: Asterisk is not restarted');
    check($r === FALSE && file_exists($marker), 'failed install_amp keeps the marker (retried on the next boot)');
    check(!file_exists($s2pLog), 'failed install_amp: sip2pjsip is not run');
    check(!file_exists($hooksLog), 'failed install_amp: post-install-amp is not run');
    // un ejecutor que falla nunca bloquea el primer arranque
    @unlink($s2pLog); @unlink($hooksLog); touch($marker); putenv('AMP_RC=0'); putenv('HOOKS_RC=4');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && read_log($hooksLog) !== '',
        'a failing post-install-amp does not fail the deferred install'); putenv('HOOKS_RC');
    // un tlaniaPBX anterior sin el ejecutor: se instala como antes
    $GLOBALS['g_installamp']['post_install_amp'] = "$scratch/no-such-runner";
    @unlink($hooksLog); touch($marker);
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && !file_exists($hooksLog), 'no post-install-amp runner: install as before');
    $GLOBALS['g_installamp']['post_install_amp'] = $hooks;
    @unlink($s2pLog); @unlink($hooksLog);
    // un convertidor que falla nunca bloquea el primer arranque (informa mediante su propio aviso)
    @unlink($s2pLog); touch($marker); putenv('AMP_RC=0'); putenv('S2P_RC=3');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && read_log($s2pLog) === "S2P --upgrade\n",
        'a failing sip2pjsip --upgrade does not fail the deferred install'); putenv('S2P_RC');
    touch($marker);
    @unlink($ampLog); putenv('AMP_RC=0');
    ob_start(); $r = action_installTlaniaPBX('en;touch /x', $marker, $amp, $ampOut); ob_end_clean();
    check(strpos(read_log($ampLog), "--language=en\n") !== FALSE, 'an invalid language falls back to en');

    // reintento acotado: cada fallo se cuenta; tras 3 el arranque ya no ejecuta install_amp
    // (el marcador permanece para el administrador) y un éxito reinicia el contador
    @unlink($attempts); touch($marker); putenv('AMP_RC=1');
    for ($i = 0; $i < 3; $i++) { ob_start(); action_installTlaniaPBX('en'); ob_end_clean(); }
    check(trim((string)@file_get_contents($attempts)) === '3' && file_exists($marker),
        'three failed install_amp runs are counted (installamp-attempts), marker kept');
    @unlink($ampLog);
    ob_start(); $r = action_installTlaniaPBX('en'); $o = ob_get_clean();
    check($r === TRUE && !file_exists($ampLog) && file_exists($marker),
        'after 3 failures install_amp is not run again and the marker is left for the administrator');
    check(strpos($o, 'not retried') !== FALSE && strpos($o, $attempts) !== FALSE,
        'the give-up message names the attempts file to remove for a new try');
    file_put_contents($attempts, "1\n"); putenv('AMP_RC=0');
    ob_start(); $r = action_installTlaniaPBX('en'); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && !file_exists($attempts),
        'a successful install_amp removes the marker and the attempts counter');

    // --cli init y --init se detienen (FALSE, salida 1) cuando falla el install_amp diferido: no se aplica
    // ninguna contraseña y tlania-firstboot conserva sus marcadores para el siguiente arranque
    $GLOBALS['langs'] = array('ipbxLang' => 'en');
    // un secreto de firma JWT ya presente: no hay nada que guardar (guardar cambia el propietario a asterisk, solo root)
    $jwt = 'pbxapijwtsecret='.base64_encode(str_repeat('k', 32))."\n";
    file_put_contents("$etc/tlania.conf", $jwt); @unlink("$scratch/mariadb.log"); @unlink($attempts);
    touch($marker); putenv('AMP_RC=1');
    putenv('TLANIA_MARIADB_PASSWORD=Maria.Pw-1'); putenv('TLANIA_ADMIN_PASSWORD=Admin.Pw-2');
    ob_start(); $r = action_cliPasswords(array(array(), array('init'))); ob_end_clean();
    putenv('TLANIA_MARIADB_PASSWORD'); putenv('TLANIA_ADMIN_PASSWORD');
    check($r === FALSE, '--cli init fails when the deferred install_amp fails');
    check(read_log("$scratch/mariadb.log") === '' && strpos((string)@file_get_contents("$etc/tlania.conf"), 'mysqlrootpwd') === FALSE,
        '--cli init applies no password after a failed install_amp');
    check(file_exists($marker), '--cli init keeps /installamp after a failed install_amp');
    // sistema instalado (contraseñas ya asignadas): ambos solían continuar hasta die() con salida 0
    register_shutdown_function(function () {
        if (empty($GLOBALS['in_action'])) return;
        print "FAIL: {$GLOBALS['in_action']} ended the process (exit 0) after a failed install_amp\n";
        exit(1);
    });
    foreach (array('--cli init' => array(array(), array('init', 'Maria.Pw-1', 'Admin.Pw-2')),
                   '--init' => NULL) as $sAction => $aOpt) {
        file_put_contents("$etc/tlania.conf", $jwt."mysqlrootpwd=Root.Pw-9\n"); touch($marker);
        $GLOBALS['in_action'] = $sAction;
        ob_start();
        $r = is_null($aOpt) ? action_initPasswords(array()) : action_cliPasswords($aOpt);
        ob_end_clean();
        $GLOBALS['in_action'] = NULL;
        check($r === FALSE && file_exists($marker),
            "$sAction on an installed system fails (exit 1) and keeps /installamp when install_amp fails");
    }
    @unlink($marker); @unlink($attempts); @unlink("$etc/tlania.conf"); $GLOBALS['g_cli_mode'] = FALSE;
    putenv('AMP_RC');
}
// --cli init (archivo de respuestas del primer arranque) también hace el trabajo de primer arranque de --init
$cliInit = substr($src, strpos($src, 'case "init":'), 2000);
check(strpos($src, "'post_install_amp' => '/usr/libexec/tlaniapbx/post-install-amp'") !== FALSE,
    'the post-install-amp runner of tlaniaPBX is /usr/libexec/tlaniapbx/post-install-amp');
check(strpos($cliInit, 'action_installTlaniaPBX(') !== FALSE, '--cli init runs the deferred install_amp');
check(preg_match("/'certificate'\\s*=> 'generate_self_signed_with_extended_key_usage'/", $cliInit) === 1,
    '--cli init creates the self-signed certificate like --init');
check(strpos($src, "'systemctl'   => '/usr/bin/systemctl'") !== FALSE, 'the restart uses /usr/bin/systemctl');

// ------------- el estado de salida de generate_self_signed.sh no se descarta
if (!function_exists('run_generate_self_signed')) {
    check(FALSE, 'run_generate_self_signed() exists');
} else {
    $gss = "$scratch/gss.sh";
    file_put_contents($gss, "#!/bin/sh\necho 'generate_self_signed: the TLS pair was created but apache2.service could not be reloaded' >&2\nexit \${GSS_RC:-0}\n");
    chmod($gss, 0755);
    $h = fopen('php://memory', 'w+');
    putenv('GSS_RC=3'); $rc = run_generate_self_signed($gss, $h); putenv('GSS_RC');
    rewind($h); $e = stream_get_contents($h);
    check($rc === 3 && strpos($e, 'apache2.service could not be reloaded') !== FALSE && strpos($e, 'exit 3') !== FALSE,
        'a failing generate_self_signed.sh is reported with its exit status and message');
    $h = fopen('php://memory', 'w+');
    $rc = run_generate_self_signed($gss, $h); rewind($h);
    check($rc === 0 && stream_get_contents($h) === '', 'a successful generate_self_signed.sh reports nothing');
    check(strpos($src, "'/usr/libexec/tlania-firstboot/generate_self_signed.sh'") !== FALSE,
        'the installed generate_self_signed.sh path is /usr/libexec/tlania-firstboot/');
}

// ------------------- un script de shell del spool puede eliminarse a sí mismo (lo hace tlania-webmail-config)
$GLOBALS['g_cli_mode'] = TRUE;
file_put_contents("$etc/tlania.conf", "mysqlrootpwd=$ROOTPW\n");
$self = "$spool/roundcubedb_webmail.sh";
file_put_contents($self, "rm -f \"\$0\"\nexit 0\n");
$other = "$spool/keep_me.sh";
file_put_contents($other, "exit 0\n");
putenv("PATH=$bin:/usr/bin:/bin");
$warnings = array();
set_error_handler(function ($no, $str) use (&$warnings) { $warnings[] = $str; return TRUE; });
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
restore_error_handler();
putenv("PATH=$bin");
check($ret === TRUE, 'apply_updatesql succeeds when a spool script removed itself');
check(count($warnings) == 0, 'no PHP warning when a spool script removed itself: '.implode(' | ', $warnings));
check(!file_exists($self) && !file_exists($other), 'spool scripts are gone after they ran');
$GLOBALS['g_cli_mode'] = FALSE;

// ----------- el primer arranque propone español (voz de Tania), el inglés sigue siendo seleccionable
$src = file_get_contents($SCRIPT);
$body = preg_match('/function action_changeLanguage\(\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
$set = strpos($body, "putenv('TLANIA_DEFAULT_LANGUAGE=es');");
$run = strpos($body, 'system("/usr/bin/tlania-change-language');
$unset = strpos($body, "putenv('TLANIA_DEFAULT_LANGUAGE');");
check($set !== FALSE && $run !== FALSE && $set < $run,
    'first boot runs tlania-change-language with TLANIA_DEFAULT_LANGUAGE=es');
check($unset !== FALSE && $unset > $run, 'TLANIA_DEFAULT_LANGUAGE is cleared after the language dialog');
check(getenv('TLANIA_DEFAULT_LANGUAGE') === FALSE, 'loading the script sets no TLANIA_DEFAULT_LANGUAGE');

// ----------- un --cli init desatendido deja un sistema nuevo en español, no en inglés
// --cli init nunca muestra el diálogo de idioma de --init; sin un idioma configurado (un
// /tmp/ipbx.lang de confianza escrito por tlania-change-language) aplica español (es) a la GUI web,
// el panel y tlaniaPBX, como defaultlanguage = es de asterisk.conf.
if (!function_exists('action_cliLanguage') || !function_exists('cli_install_language')) {
    check(FALSE, 'action_cliLanguage() and cli_install_language() exist');
} else {
    $GLOBALS['g_cli_mode'] = TRUE;
    $cl = "$scratch/tlania-change-language"; $clLog = "$scratch/change-language.log";
    file_put_contents($cl, "#!/bin/sh\nprintf 'ARGS[%s] DEFAULT[%s]\\n' \"\$*\" \"\${TLANIA_DEFAULT_LANGUAGE:-}\" >> "
        .escapeshellarg($clLog)."\nexit \${CL_RC:-0}\n");
    chmod($cl, 0755);
    ob_start(); $r = action_cliLanguage(FALSE, $cl); $out = ob_get_clean();
    check($r === TRUE, 'no configured language: action_cliLanguage succeeds');
    check(@file_get_contents($clLog) === "ARGS[es] DEFAULT[]\n",
        'no configured language: tlania-change-language es runs (no dialog): '.trim((string)@file_get_contents($clLog)));
    check(strpos($out, 'es') !== FALSE, '--cli reports the language it applied: '.trim($out));
    @unlink($clLog);
    ob_start(); $r = action_cliLanguage(TRUE, $cl); ob_end_clean();
    check($r === TRUE && @file_get_contents($clLog) === "ARGS[] DEFAULT[]\n",
        'a configured language (/tmp/ipbx.lang) is applied as chosen: tlania-change-language without argument');
    @unlink($clLog);
    putenv('CL_RC=1');
    ob_start(); $r = action_cliLanguage(FALSE, $cl); ob_end_clean();
    putenv('CL_RC');
    check($r === FALSE, 'a failing tlania-change-language is reported (FALSE)');
    check(cli_install_language(array('ipbxLang' => 'en'), FALSE) === 'es_ES',
        'no configured language: install_amp gets --language=es_ES');
    check(cli_install_language(array('ipbxLang' => 'fr_FR'), TRUE) === 'fr_FR',
        'a configured language reaches install_amp unchanged');
    // el flujo --cli init lo aplica una vez asignadas las contraseñas; --change nunca lo hace
    $cliBody = preg_match('/function action_cliPasswords\(\$opt\)\s*\{(.*?)\n\}/s', file_get_contents($SCRIPT), $m) ? $m[1] : '';
    $init = strpos($cliBody, 'case "init":'); $chg = strpos($cliBody, 'case "change":');
    $web = strpos($cliBody, 'tlania_cli_web_passwd(TRUE, $sAdmin)', (int)$init);
    $lang = strpos($cliBody, 'action_cliLanguage(', (int)$init);
    check($init !== FALSE && $web !== FALSE && $lang !== FALSE && $web < $lang && $lang < $chg,
        '--cli init applies the language after the web password, inside the init case');
    check(substr_count($cliBody, 'action_cliLanguage(') === 1, '--cli change does not touch the language');
    @unlink($cl);
    $GLOBALS['g_cli_mode'] = FALSE;
}

// ------- spool: un script que falla nunca detiene a los siguientes; el primer arranque lo reintenta
// 02-asteriskuser-password.sql falla (el cliente sale con 1); un .sql posterior y el .sh del webmail
// se ejecutan igualmente y salen del spool; el fallido permanece, apply_updatesql() devuelve FALSE e
// indica en la consola qué script falló; record_spool_result() conserva spool-pending.
$GLOBALS['g_cli_mode'] = TRUE;
$failBin = "$scratch/bin-fail";
mkdir($failBin, 0700);
file_put_contents("$failBin/mariadb", "#!/bin/sh\n/usr/bin/cat > /dev/null\necho 'ERROR 1045 access denied' >&2\nexit 1\n");
chmod("$failBin/mariadb", 0755);
$ran = "$scratch/webmail-ran";
file_put_contents("$spool/02-asteriskuser-password.sql", "GRANT x;\n");
file_put_contents("$spool/10-later.sql", "SELECT 1;\n");
file_put_contents("$spool/roundcubedb_webmail.sh", "touch ".escapeshellarg($ran)."\nexit 0\n");
@unlink("$scratch/console.log");
putenv("PATH=$failBin:/usr/bin:/bin");
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
putenv("PATH=$bin");
$console = read_log("$scratch/console.log");
check($ret === FALSE, 'spool: a failing script makes apply_updatesql() return FALSE');
check(file_exists($ran), 'spool: a later shell script still runs after a failed .sql');
check(!file_exists("$spool/roundcubedb_webmail.sh"), 'spool: the later script that succeeded leaves the spool');
check(file_exists("$spool/02-asteriskuser-password.sql"), 'spool: the failed script stays in the spool');
check(file_exists("$spool/10-later.sql"), 'spool: a later .sql that failed too stays (same failing client)');
check(strpos($console, "$spool/02-asteriskuser-password.sql") !== FALSE && strpos($console, 'failed') !== FALSE,
    'spool: the console names the failed script: '.trim($console));
@unlink("$spool/10-later.sql");
// un .sql posterior se ejecuta cuando el cliente vuelve a funcionar: el fallido solo se bloquea a sí mismo
file_put_contents("$spool/02-asteriskuser-password.sql", "GRANT x;\n");
$sh = "$spool/zz-ok.sh"; file_put_contents($sh, "exit 0\n");
$bad = "$spool/03-bad.sh"; file_put_contents($bad, "echo broken; exit 7\n");
putenv("PATH=$bin:/usr/bin:/bin");
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
putenv("PATH=$bin");
check($ret === FALSE && file_exists($bad) && !file_exists($sh) && !file_exists("$spool/02-asteriskuser-password.sql"),
    'spool: a failing .sh stays, the .sql and the later .sh are applied and removed');
@unlink($bad);

// record_spool_result(): el estado de reintento del primer arranque
@unlink("$scratch/spool-pending");
if (!function_exists('record_spool_result')) {
    check(FALSE, 'record_spool_result() exists');
} else {
    ob_start(); $r = record_spool_result(FALSE); ob_end_clean();
    check($r === TRUE && file_exists("$scratch/spool-pending"),
        'spool: a failure leaves spool-pending so the next boot retries');
    check(strpos(read_log("$scratch/console.log"), 'next boot') !== FALSE,
        'spool: the console says the next boot retries');
    ob_start(); $r = record_spool_result(TRUE); ob_end_clean();
    check($r === TRUE && !file_exists("$scratch/spool-pending"), 'spool: success clears spool-pending');
    $GLOBALS['g_spool']['pending'] = "$scratch/no-such-dir/spool-pending";
    ob_start(); $r = record_spool_result(FALSE); ob_end_clean();
    check($r === FALSE, 'spool: a failure that cannot be recorded fails the caller');
    $GLOBALS['g_spool']['pending'] = "$scratch/spool-pending";
}
// ambos invocadores del primer arranque registran el resultado; --apply-spool reintenta sin ningún diálogo
$src = file_get_contents($SCRIPT);
$cliBody = preg_match('/function action_cliPasswords\(\$opt\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
$initBody = preg_match('/function action_initPasswords\(\$opt\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
// ambos ejecutan el primer arranque mediante run_first_boot_init(), que lo registra
$fbBody = preg_match('/function run_first_boot_init\(array \$aSteps\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
check(strpos($fbBody, 'if (!record_spool_result(apply_updatesql())) return FALSE;') !== FALSE
    && strpos($cliBody, 'run_first_boot_init(') !== FALSE,
    '--cli init records the spool result (spool-pending) and fails when it cannot');
check(strpos($fbBody, 'if (!record_spool_result(apply_updatesql())) return FALSE;') !== FALSE
    && strpos($initBody, 'run_first_boot_init(') !== FALSE,
    '--init records the spool result (spool-pending) and fails when it cannot');
check(!preg_match('/^\s*apply_updatesql\(\);/m', $src), 'no caller ignores the result of apply_updatesql()');
check(strpos($src, "'apply-spool'") !== FALSE && strpos($src, "case '--apply-spool':") !== FALSE,
    '--apply-spool option (the first-boot retry)');
check(strpos($src, "'/var/lib/tlania/modules/.lock'") !== FALSE
    && strpos($src, "'/var/lib/tlania-firstboot/spool-pending'") !== FALSE,
    'spool: the lock of tlania-module-sync and the first-boot marker are the installed paths');

// el bloqueo de tlania-module-sync: mientras otro lo tenga, no se ejecuta ningún script
$held = "$spool/held.sh"; $heldRan = "$scratch/held-ran";
file_put_contents($held, "touch ".escapeshellarg($heldRan)."\nexit 0\n");
@mkdir("$scratch/modules", 0700);
$lk = fopen("$scratch/modules/.lock", 'a');
flock($lk, LOCK_EX);
$GLOBALS['g_spool']['lock_wait'] = 1;
@unlink("$scratch/console.log");
putenv("PATH=$bin:/usr/bin:/bin");
$t0 = microtime(TRUE);
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
$waited = microtime(TRUE) - $t0;
check($ret === FALSE && !file_exists($heldRan) && file_exists($held),
    'lock: while tlania-module-sync holds the lock no spool script runs (FALSE)');
check($waited >= 0.9, 'lock: it waits for the lock before giving up');
check(strpos(read_log("$scratch/console.log"), 'lock') !== FALSE, 'lock: the console says the lock was held');
flock($lk, LOCK_UN); fclose($lk);
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
putenv("PATH=$bin");
check($ret === TRUE && file_exists($heldRan) && !file_exists($held), 'lock: once released the script runs');
// un directorio de bloqueo ausente se crea (como hace tlania-module-sync)
$GLOBALS['g_spool']['lock'] = "$scratch/newdir/modules/.lock";
ob_start(); $ret = apply_updatesql($spool); ob_end_clean();
check($ret === TRUE && file_exists("$scratch/newdir/modules/.lock"), 'lock: a missing lock directory is created');
$GLOBALS['g_spool']['lock'] = "$scratch/modules/.lock";
$GLOBALS['g_cli_mode'] = FALSE;

// ------------------------------------------- rutas fatales: mensaje en stderr, estado de salida 1
// die("...")/exit("...") imprimen en stdout y salen con 0: tlania-firstboot, change-passwords
// y la unidad de systemd tomaban un error fatal por un éxito. Cada uno se ejecuta en un proceso hijo
// (exit lo termina); systemctl se sustituye por un doble que falla o tiene éxito.
function run_fatal($sSrcFile, $sCall)
{
    global $scratch;
    $out = "$scratch/fatal.stdout"; $err = "$scratch/fatal.stderr";
    $p = proc_open(array(PHP_BINARY, '-r', 'define("TLANIA_HELPER_NO_MAIN", TRUE);'
        .' eval("?>".file_get_contents($argv[1])); '.$sCall, $sSrcFile),
        array(0 => array('file', '/dev/null', 'r'), 1 => array('file', $out, 'w'),
            2 => array('file', $err, 'w')), $pipes);
    $rc = proc_close($p);
    return array($rc, (string)@file_get_contents($out), (string)@file_get_contents($err));
}
$ctlFail = "$scratch/systemctl-fail"; $ctlOk = "$scratch/systemctl-ok";
file_put_contents($ctlFail, "#!/bin/sh\nexit 3\n"); chmod($ctlFail, 0755);
file_put_contents($ctlOk, "#!/bin/sh\nexit 0\n"); chmod($ctlOk, 0755);
file_put_contents("$scratch/ap-ctlfail.php", str_replace('/usr/bin/systemctl', $ctlFail, $src));
file_put_contents("$scratch/ap-ctlok.php", str_replace('/usr/bin/systemctl', $ctlOk, $src));
$fatals = array(
    array("$scratch/ap-ctlfail.php", 'check_mysql_running();',
        'FATAL: unable to start MariaDB database server!', 'MariaDB cannot be started'),
    array("$scratch/ap-ctlok.php", 'action_cliPasswords(array(array(), array()));',
        "Parameter for --cli must be nonempty. 'init' and 'change' are valid parameters", '--cli without a parameter'),
    array("$scratch/ap-ctlok.php", 'action_cliPasswords(array(array(), array("bogus")));',
        'Not a valid option for cli: init or change', '--cli with an unknown parameter'),
    array("$scratch/ap-ctlok.php", 'validate_passwd_cli(array(array(), array("init")));',
        'MariaDB root password must be nonempty.', 'no MariaDB password'),
    array("$scratch/ap-ctlok.php", 'validate_passwd_cli(array(array(), array("init", "Good.pw1")));',
        'Admin root password must be nonempty.', 'no admin password'),
    array("$scratch/ap-ctlok.php", 'char_validate_passwd("bad;pw", "Admin");',
        'Admin password may only contain alphanumeric characters, spaces, or the following: .@=_!-.',
        'a password with a forbidden character'),
);
foreach ($fatals as $f) {
    list($rc, $sOut, $sErr) = run_fatal($f[0], $f[1]);
    check($rc === 1, "fatal ($f[3]): exit status 1 (got $rc)");
    check(strpos($sErr, $f[2]) !== FALSE && strpos($sOut, $f[2]) === FALSE,
        "fatal ($f[3]): the message goes to stderr, not stdout");
}
// comportamiento anterior conservado: MariaDB ya en ejecución (o iniciada) -> sin mensaje, salida 0
list($rc, $sOut, $sErr) = run_fatal("$scratch/ap-ctlok.php", 'var_dump(check_mysql_running());');
check($rc === 0 && $sErr === '' && strpos($sOut, 'FATAL') === FALSE,
    'MariaDB active: check_mysql_running() goes on (exit 0, nothing on stderr)');
check(preg_match('/\b(die|exit)\s*\(\s*["\']/', file_get_contents($SCRIPT)) === 0,
    'no die("...")/exit("...") left: a message never travels with exit status 0');
// el punto de entrada real (Console_Getopt de php-pear): --cli sin parámetro falla con 1
if (@include_once 'Console/Getopt.php') {
    $p = proc_open(array(PHP_BINARY, $SCRIPT, '--cli'), array(0 => array('file', '/dev/null', 'r'),
        1 => array('file', "$scratch/main.stdout", 'w'), 2 => array('file', "$scratch/main.stderr", 'w')), $pipes);
    $rc = proc_close($p);
    check($rc === 1 && strpos((string)@file_get_contents("$scratch/main.stderr"), 'Parameter for --cli must be nonempty') !== FALSE,
        "tlania-admin-passwords --cli (no parameter): exit 1, message on stderr (got $rc)");
} else {
    print "SKIP: Console/Getopt.php (php-pear) not installed: entry point not run\n";
}

// ------------- first boot resumable per step (--init, --cli init)
// La contraseña de root de MariaDB llega a /etc/tlania.conf antes de los pasos posteriores (spool, certificado,
// contraseña del administrador web). Un paso posterior que fallaba dejaba "Password configuration already present."
// (salida 0) en cada arranque posterior: tlania-firstboot eliminaba pending y la contraseña del administrador web
// nunca se asignaba. Ahora los pasos terminados se registran (root 0600, bajo /var/lib/tlania-firstboot/)
// hasta que el último tiene éxito; una nueva ejecución los omite y completa los demás sin pedir
// ni cambiar la contraseña de MariaDB; "already present" (salida 0) solo cuando todo está hecho.
check(strpos($src, "'state' => '/var/lib/tlania-firstboot/init-steps'") !== FALSE,
    'first boot: the step state is /var/lib/tlania-firstboot/init-steps');
$jwtLine = 'pbxapijwtsecret='.base64_encode(str_repeat('k', 32))."\n";
if (!function_exists('run_first_boot_init')) {
    check(FALSE, 'run_first_boot_init() exists (first boot resumable per step)');
} else {
    $fbDir = "$scratch/fb-state"; mkdir($fbDir, 0700);
    $fbState = "$fbDir/init-steps";
    $GLOBALS['g_firstboot']['state'] = $fbState;
    $fbSpool = "$scratch/fb-spool"; mkdir($fbSpool, 0700);
    $savedSpoolDir = $GLOBALS['g_spool']['dir'];
    $GLOBALS['g_spool']['dir'] = $fbSpool;
    $GLOBALS['g_cli_mode'] = TRUE;
    $calls = array('mariadb' => 0, 'cyrus' => 0, 'certificate' => 0, 'web' => 0);
    $webOk = FALSE; $cyrusOk = TRUE;
    $fbSteps = array(
        // como tlania_cli_mysql_passwd(): la contraseña se guarda en cuanto se asigna
        'mariadb' => function () use (&$calls) {
            $calls['mariadb']++;
            global $etc;
            return file_put_contents("$etc/tlania.conf", "mysqlrootpwd=Maria.Pw-1\n", FILE_APPEND) !== FALSE;
        },
        'cyrus' => function () use (&$calls, &$cyrusOk) { $calls['cyrus']++; return $cyrusOk; },
        'certificate' => function () use (&$calls) { $calls['certificate']++; return TRUE; },
        'web' => function () use (&$calls, &$webOk) { $calls['web']++; return $webOk; },
    );
    $fbRun = function () use (&$fbSteps) {
        ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
        return array($r, $o);
    };
    // 1. sistema nuevo; el paso de la contraseña del administrador web falla después de que MariaDB tuvo éxito
    file_put_contents("$etc/tlania.conf", $jwtLine);
    list($r, $o) = $fbRun();
    $k = load_keys();
    check($r === FALSE && $calls === array('mariadb' => 1, 'cyrus' => 1, 'certificate' => 1, 'web' => 1),
        'first boot: a failing web password step fails the run after MariaDB and the certificate ran');
    check(isset($k['mysqlrootpwd']) && $k['mysqlrootpwd'] === 'Maria.Pw-1',
        'first boot: the MariaDB root password stays saved after the later failure');
    check(is_file($fbState) && (fileperms($fbState) & 0777) === 0600,
        'first boot: the step state is kept (mode 0600) while a step is missing');
    $st = is_file($fbState) ? file($fbState, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) : array();
    check(in_array('cyrus', $st) && in_array('certificate', $st) && !in_array('web', $st),
        'first boot: the state records the certificate as done and the web password as missing: '.implode(',', $st));
    // 2. nueva ejecución: se reanuda, no se pide ni cambia MariaDB, se omite el certificado, se completa la contraseña web
    $webOk = TRUE;
    list($r, $o) = $fbRun();
    $k = load_keys();
    check($r === TRUE, 'first boot re-run: completes the missing step (TRUE)');
    check($calls['mariadb'] === 1 && $calls['cyrus'] === 1 && $calls['certificate'] === 1 && $calls['web'] === 2,
        'first boot re-run: only the web password step runs again (MariaDB and certificate skipped): '.json_encode($calls));
    check(strpos($o, 'already present') === FALSE && stripos($o, 'resum') !== FALSE,
        'first boot re-run: says it resumes, not "already present": '.trim($o));
    check($k['mysqlrootpwd'] === 'Maria.Pw-1', 'first boot re-run: the MariaDB root password is unchanged');
    check(!file_exists($fbState), 'first boot re-run: the step state is removed once every step succeeded');
    // 3. a third run: complete -> "already present" (NULL: exit 0), nothing runs
    list($r, $o) = $fbRun();
    check($r === NULL && strpos($o, 'Password configuration already present.') !== FALSE
        && $calls === array('mariadb' => 1, 'cyrus' => 1, 'certificate' => 1, 'web' => 2),
        'first boot complete: "already present" (exit 0) and no step runs');
    // 4. un sistema configurado antes de que existiera este estado (sin archivo de estado): completo
    file_put_contents("$etc/tlania.conf", "mysqlrootpwd=$ROOTPW\n");
    list($r, $o) = $fbRun();
    check($r === NULL && $calls['web'] === 2, 'configured system without step state: "already present"');
    // 5. todos los pasos registrados (no ocurrió el unlink final): también completo
    file_put_contents($fbState, "cyrus\ncertificate\nweb\n"); chmod($fbState, 0600);
    list($r, $o) = $fbRun();
    check($r === NULL && $calls['web'] === 2, 'every step recorded: "already present"');
    // 6. detenido justo después de MariaDB (estado vacío): se ejecutan el certificado y la contraseña web
    file_put_contents($fbState, ''); chmod($fbState, 0600);
    list($r, $o) = $fbRun();
    check($r === TRUE && $calls === array('mariadb' => 1, 'cyrus' => 2, 'certificate' => 2, 'web' => 3) && !file_exists($fbState),
        'stopped after MariaDB: Cyrus, certificate and web password completed, MariaDB not asked: '.json_encode($calls));
    // 6b. la contraseña de administrador de Cyrus (saslpasswd2) falla justo después de guardar la contraseña de MariaDB.
    // Antes: el estado quedaba vacío, el paso de Cyrus formaba parte del paso de MariaDB, y
    // toda ejecución posterior lo omitía: la cuenta de Cyrus nunca se creaba.
    file_put_contents("$etc/tlania.conf", $jwtLine); @unlink($fbState);
    $calls = array('mariadb' => 0, 'cyrus' => 0, 'certificate' => 0, 'web' => 0);
    $cyrusOk = FALSE;
    ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
    $st = is_file($fbState) ? file($fbState, FILE_IGNORE_NEW_LINES | FILE_SKIP_EMPTY_LINES) : array('(none)');
    check($r === FALSE && $calls === array('mariadb' => 1, 'cyrus' => 1, 'certificate' => 0, 'web' => 0)
        && isset(load_keys()['mysqlrootpwd']) && is_file($fbState) && !in_array('cyrus', $st),
        'first boot: a failing Cyrus step fails the run after the MariaDB password was saved, state kept without cyrus: '
        .json_encode($calls).' state='.implode(',', $st));
    $cyrusOk = TRUE;
    ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
    check($r === TRUE && $calls === array('mariadb' => 1, 'cyrus' => 2, 'certificate' => 1, 'web' => 1)
        && !file_exists($fbState) && strpos($o, 'already present') === FALSE,
        'first boot re-run after a Cyrus failure: Cyrus retried (MariaDB not), then the rest: '.json_encode($calls).' '.trim($o));
    ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
    check($r === NULL && $calls['cyrus'] === 2, 'first boot after the Cyrus retry: "already present"');
    // un estado de 5.0.0.17 (sin línea cyrus): el paso de Cyrus se ejecuta de nuevo al reanudar
    file_put_contents($fbState, "certificate\n"); chmod($fbState, 0600);
    ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
    check($r === TRUE && $calls['cyrus'] === 3 && $calls['certificate'] === 1 && $calls['web'] === 2,
        'state without a cyrus line: the Cyrus step is completed on the resume: '.json_encode($calls));
    // 7. el estado no se puede registrar: no se cambia nada (MariaDB no se toca), FALSE
    file_put_contents("$etc/tlania.conf", $jwtLine);
    $GLOBALS['g_firstboot']['state'] = "$scratch/no-such-dir/init-steps";
    ob_start(); $r = run_first_boot_init($fbSteps); $o = ob_get_clean();
    check($r === FALSE && $calls['mariadb'] === 1 && !isset(load_keys()['mysqlrootpwd']),
        'first boot: a state that cannot be recorded fails before the MariaDB password is changed');
    $GLOBALS['g_firstboot']['state'] = $fbState;
    $GLOBALS['g_spool']['dir'] = $savedSpoolDir;
    $GLOBALS['g_cli_mode'] = FALSE;
}
// --init y --cli init pasan ambos por los pasos reanudables; --init pregunta solo lo que falta
$src = file_get_contents($SCRIPT);
$cliBody = preg_match('/function action_cliPasswords\(\$opt\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
$initBody = preg_match('/function action_initPasswords\(\$opt\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
check(strpos($cliBody, 'run_first_boot_init(') !== FALSE && strpos($initBody, 'run_first_boot_init(') !== FALSE,
    '--cli init and --init run the first boot through run_first_boot_init()');
check(strpos($initBody, "'mariadb'") !== FALSE && strpos($initBody, 'tlania_prompt_mysql_passwd(FALSE)') !== FALSE
    && strpos($initBody, 'tlania_prompt_web_passwd(FALSE)') !== FALSE,
    '--init: the MariaDB dialog is a step of its own (skipped on a resume), the web dialog another');
// la contraseña de administrador de Cyrus es un paso propio en ambos invocadores, con la contraseña de MariaDB guardada
check(strpos($cliBody, "'cyrus'") !== FALSE && strpos($initBody, "'cyrus'") !== FALSE
    && strpos($cliBody, 'tlania_cli_mysql_passwd($sMariaDB, FALSE)') !== FALSE,
    '--cli init and --init: the Cyrus password is a resumable step, not part of the MariaDB step');
$cyFn = preg_match('/function first_boot_cyrus_passwd\(\)\s*\{(.*?)\n\}/s', $src, $m) ? $m[1] : '';
check(strpos($cyFn, "mysqlrootpwd") !== FALSE && strpos($cyFn, 'set_cyrus_password(') !== FALSE,
    'first boot Cyrus step: saslpasswd2 with the MariaDB root password saved in /etc/tlania.conf');
// el --cli init real en un proceso hijo: contraseña de MariaDB asignada, certificado hecho, contraseña web
// ausente (la base de datos no es alcanzable aquí: puerto 1). Antes: "already present", salida 0.
$fbE2e = "$scratch/fb-e2e"; mkdir($fbE2e, 0700);
file_put_contents("$fbE2e/tlania.conf", $jwtLine."mysqlrootpwd=Maria.Pw-1\n");
file_put_contents("$fbE2e/init-steps", "cyrus\ncertificate\n"); chmod("$fbE2e/init-steps", 0600);
mkdir("$fbE2e/spool", 0700);
file_put_contents("$scratch/ap-fb.php", str_replace(array('/usr/bin/systemctl', 'mysql:host=localhost'),
    array($ctlOk, 'mysql:host=127.0.0.1;port=1'), $src));
$fbCall = '$GLOBALS["PASSWD_PATH"] = array('.var_export("$fbE2e/tlania.conf", TRUE).');'
    .' $GLOBALS["g_mysql_running"] = TRUE;'
    .' $GLOBALS["g_firstboot"]["state"] = '.var_export("$fbE2e/init-steps", TRUE).';'
    .' $GLOBALS["g_installamp"]["marker"] = '.var_export("$fbE2e/no-installamp", TRUE).';'
    .' $GLOBALS["g_spool"] = array("dir" => '.var_export("$fbE2e/spool", TRUE).', "lock" => '
    .var_export("$fbE2e/.lock", TRUE).', "lock_wait" => 2, "pending" => '.var_export("$fbE2e/spool-pending", TRUE)
    .', "console" => '.var_export("$fbE2e/console.log", TRUE).');'
    .' $GLOBALS["g_language"]["lang_file"] = '.var_export("$fbE2e/ipbx.lang", TRUE).';'
    .' $GLOBALS["g_cli_mode"] = TRUE; $GLOBALS["langs"] = array("ipbxLang" => "en");'
    .' exit(action_cliPasswords(array(array(), array("init", "Other.Maria-9", "Admin.Pw-2"))) ? 0 : 1);';
list($rc, $sOut, $sErr) = run_fatal("$scratch/ap-fb.php", $fbCall);
check($rc === 1 && strpos($sOut, 'already present') === FALSE,
    "--cli init with the web password missing: no \"already present\", the step fails (exit $rc): ".trim($sOut.' '.$sErr));
check(is_file("$fbE2e/init-steps") && strpos((string)@file_get_contents("$fbE2e/tlania.conf"), "mysqlrootpwd=Maria.Pw-1\n") !== FALSE,
    '--cli init resume: the step state is kept and the MariaDB password is not changed');

// ------------- C-17: el secreto de AMI también llega a phpagi.conf y a asterisk.phpagiconf
// Al cambiar la contraseña de administración, manager.conf, amportal.conf y
// extensions_additional.conf recibían el nuevo secreto de AMI, pero /etc/asterisk/phpagi.conf
// conservaba el anterior y la tabla asterisk.phpagiconf (de la que tlaniaPBX regenera
// phpagi.conf en «Aplicar Cambios») también. Se ejecuta en un proceso hijo con las rutas de
// /etc redirigidas al directorio temporal y una base MariaDB simulada que registra cada sentencia.
$c17 = "$scratch/c17";
mkdir($c17, 0700);
$c17Files = array(
    '/etc/asterisk/phpagi.conf' => "$c17/phpagi.conf",
    '/etc/asterisk/manager.conf' => "$c17/manager.conf",
    '/etc/amportal.conf' => "$c17/amportal.conf",
    '/etc/asterisk/extensions_additional.conf' => "$c17/extensions_additional.conf",
    '/usr/sbin/asterisk' => "$ctlOk",
    '/var/lib/asterisk/bin/module_admin' => "$ctlOk",
);
file_put_contents("$scratch/ap-c17.php", str_replace(array_keys($c17Files), array_values($c17Files), $src));
file_put_contents("$scratch/c17-db.php", '<?php
class C17Sth {
    private $q;
    function __construct($q) { $this->q = $q; }
    function execute($a = NULL) {
        file_put_contents(getenv("C17_DBLOG"), json_encode(array($this->q, $a))."\n", FILE_APPEND);
        return TRUE;
    }
    function fetchAll($m = NULL, $c = NULL) { return array(); }
    function fetch($m = NULL) {
        return array("N" => (getenv("C17_TABLES") === "absent" && strpos($this->q, "information_schema") !== FALSE) ? 0 : 1);
    }
    function closeCursor() { return TRUE; }
}
class C17Db {
    function prepare($q) { return new C17Sth($q); }
    function exec($q) { return 0; }
}
');
$phpagiOther = "[phpagi]\ndebug=false\nerror_handler=true\nadmin=\"\"\nhostname=\"\"\ntempdir=\"/var/spool/asterisk/tmp/\"\n\n";
$phpagiTail = "\n[fastagi]\nsetuid=true\nbasedir=\"/var/lib/asterisk/agi-bin/\"\n\n"
    ."[festival]\ntext2wave=\"/usr/bin/text2wave\"\n";
$phpagiConf = function ($sSecretLine) use ($phpagiOther, $phpagiTail) {
    return $phpagiOther."[asmanager]\nserver=\"localhost\"\nport=\"5038\"\nusername=\"admin\"\n"
        .$sSecretLine."\n".$phpagiTail;
};
$c17Reset = function () use ($c17, $phpagiConf) {
    file_put_contents("$c17/phpagi.conf", $phpagiConf('secret="OldAmi.Pw_0"'));
    chmod("$c17/phpagi.conf", 0640);
    file_put_contents("$c17/manager.conf", "[general]\nenabled = yes\n\n[admin]\nsecret = OldAmi.Pw_0\nread = all\n");
    chmod("$c17/manager.conf", 0640);
    file_put_contents("$c17/amportal.conf", "AMPDBUSER=root\nAMPMGRPASS=OldAmi.Pw_0\nX=1\n");
    file_put_contents("$c17/extensions_additional.conf", "[globals]\nAMPMGRPASS =OldAmi.Pw_0\n");
};
// Cambia la contraseña de AMI como lo hace el script (lista de la fase 1 + fase 2)
$c17Change = function ($sPw, $sTables = 'present') use ($scratch) {
    @unlink("$scratch/c17-db.log");
    putenv("C17_DBLOG=$scratch/c17-db.log");
    putenv("C17_TABLES=$sTables");
    $r = run_fatal("$scratch/ap-c17.php", 'require "'.$scratch.'/c17-db.php"; $GLOBALS["g_cli_mode"] = TRUE;'
        .' $u = phase1_mkarray_updates_passwd("x", "'.$sPw.'");'
        .' $up = array("Asterisk Manager Interface password" => $u["Asterisk Manager Interface password"]);'
        .' exit(phase2_cond_updates($up, new C17Db(), "'.$sPw.'") ? 0 : 1);');
    $log = array_map(function ($l) { return json_decode($l, TRUE); },
        array_filter(explode("\n", (string)@file_get_contents("$scratch/c17-db.log"))));
    return array($r[0], $r[1], $r[2], $log);
};
$c17PhpagiUpdates = function ($log) {
    return array_values(array_filter($log, function ($e) {
        return preg_match('/^UPDATE\s+asterisk\.phpagiconf\s+SET\s+asman_secret\s*=\s*\?/i', $e[0]);
    }));
};

$c17Reset();
$inodeBefore = fileinode("$c17/phpagi.conf");
list($rc, $sOut, $sErr, $log) = $c17Change('First.Ami_1');
clearstatcache();
check($rc === 0, "C-17: the AMI password change succeeds (exit $rc)");
check(file_get_contents("$c17/phpagi.conf") === $phpagiConf('secret="First.Ami_1"'),
    'C-17: phpagi.conf gets the new AMI secret and every other line is kept');
check((fileperms("$c17/phpagi.conf") & 07777) === 0640 && fileowner("$c17/phpagi.conf") === posix_geteuid()
    && fileinode("$c17/phpagi.conf") !== $inodeBefore,
    'C-17: phpagi.conf is replaced atomically and keeps its mode and owner');
$upd = $c17PhpagiUpdates($log);
check(count($upd) === 1 && $upd[0][1] === array('First.Ami_1', 'admin')
    && strpos($upd[0][0], 'First.Ami_1') === FALSE,
    'C-17: asterisk.phpagiconf.asman_secret is updated with bound parameters for the admin AMI user');
check(file_get_contents("$c17/manager.conf") === "[general]\nenabled = yes\n\n[admin]\nsecret = First.Ami_1\nread = all\n"
    && file_get_contents("$c17/amportal.conf") === "AMPDBUSER=root\nAMPMGRPASS=First.Ami_1\nX=1\n"
    && file_get_contents("$c17/extensions_additional.conf") === "[globals]\nAMPMGRPASS =First.Ami_1\n",
    'C-17: manager.conf, amportal.conf and extensions_additional.conf change as before');
check(strpos($sOut.$sErr, 'First.Ami_1') === FALSE, 'C-17: the new secret is not printed on stdout or stderr');

// segundo cambio consecutivo: todos los archivos terminan con el mismo secreto, sin líneas duplicadas
list($rc, $sOut, $sErr, $log) = $c17Change('Second.Ami_2');
$all = '';
foreach (array('phpagi.conf', 'manager.conf', 'amportal.conf', 'extensions_additional.conf') as $f)
    $all .= file_get_contents("$c17/$f");
check($rc === 0 && file_get_contents("$c17/phpagi.conf") === $phpagiConf('secret='.'"Second.Ami_2"')
    && substr_count($all, 'Second.Ami_2') === 4 && strpos($all, 'First.Ami_1') === FALSE,
    'C-17: after two consecutive changes every file holds the second secret exactly once');
$upd = $c17PhpagiUpdates($log);
check(count($upd) === 1 && $upd[0][1] === array('Second.Ami_2', 'admin'),
    'C-17: the second change updates asterisk.phpagiconf again');
check(strpos($sOut.$sErr, 'Second.Ami_2') === FALSE, 'C-17: the second secret is not printed either');

// instalación nueva: sin phpagi.conf ni tabla phpagiconf el cambio sigue funcionando
unlink("$c17/phpagi.conf");
list($rc, $sOut, $sErr, $log) = $c17Change('Third.Ami_3', 'absent');
clearstatcache();
check($rc === 0 && !file_exists("$c17/phpagi.conf") && count($c17PhpagiUpdates($log)) === 0
    && strpos(file_get_contents("$c17/manager.conf"), 'secret = Third.Ami_3') !== FALSE,
    'C-17: a missing phpagi.conf and phpagiconf table are skipped (file not created, no UPDATE)');

// phpagi.conf que usa otro usuario de AMI: su secreto no es el de admin y no se toca
$other = $phpagiOther."[asmanager]\nserver=\"localhost\"\nport=\"5038\"\nusername=\"agiuser\"\nsecret=\"Agi.Own_9\"\n".$phpagiTail;
file_put_contents("$c17/phpagi.conf", $other);
list($rc, $sOut, $sErr, $log) = $c17Change('Fourth.Ami_4');
check($rc === 0 && file_get_contents("$c17/phpagi.conf") === $other,
    'C-17: phpagi.conf with a non-admin AMI user keeps its own secret');

// ---------------------------------------------------------------- result
if ($failures == 0) {
    rm_tree($scratch);
    print "OK\n";
    exit(0);
}
print "$failures check(s) failed; scratch kept in $scratch\n";
exit(1);
