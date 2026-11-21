<?php
/*
 * Pruebas de comportamiento de tlania-admin-passwords:
 *  - el modo --cli informa el estado en stdout y nunca ejecuta dialog(1);
 *  - los scripts de MariaDB van al cliente "mariadb" cuando está presente (con alternativa
 *    a "mysql"), con la contraseña de root en MYSQL_PWD y nunca en argv;
 *  - manager.conf (y todo otro archivo reescrito) se reemplaza atómicamente:
 *    archivo temporal en el mismo directorio + rename(), modo y propietario conservados.
 *
 * Ejecutar: php tests/admin_passwords_test.php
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
$src = file_get_contents($SCRIPT);
if ($src === FALSE) { fwrite(STDERR, "cannot read $SCRIPT\n"); exit(1); }
$src = preg_replace('/^#![^\n]*\n/', '', $src);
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

// ------------------------- MariaDB root: never create root@'%' (T4.12)
// A GRANT without host creates root@'%'; the root password must only be set
// for root@localhost, and the root@'%' that older versions created implicitly
// (same password hash as root@localhost) is dropped.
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
    $grants = array_values(array_filter($db->execs, function ($q) { return stripos($q, 'GRANT') === 0; }));
    check($grants === array("GRANT USAGE ON *.* TO root@localhost IDENTIFIED BY 'New.Root_pw1'"),
        'only root@localhost gets the new password (previous behaviour kept)');
    check(count(array_filter($db->execs, function ($q) { return preg_match('/TO\s+root\s+IDENTIFIED/i', $q); })) == 0,
        'no GRANT without host (it would create root@\'%\')');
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
}
check(function_exists('drop_implicit_remote_root'), 'drop_implicit_remote_root() exists');
// MariaDB < 10.4 keeps mysql_native_password hashes in Password (authentication_string is
// empty): compare the effective hash and never match two empty hashes; plain DROP USER
// (IF EXISTS only exists from MariaDB 10.1.3; the SELECT already proved the account exists).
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

// ------------------------- install_amp deferred by the tlaniaPBX package (/installamp, T2.5)
// First boot runs it; the marker is removed only after a successful run (a failure is retried
// on the next boot), the MariaDB root password (when already set) travels in the environment.
if (!function_exists('action_installTlaniaPBX')) {
    check(FALSE, 'action_installTlaniaPBX() exists');
} else {
    $GLOBALS['g_cli_mode'] = TRUE;      // dialog_infobox prints instead of running dialog(1)
    $marker = "$scratch/installamp"; $ampLog = "$scratch/amp.log"; $ampOut = "$scratch/install.log";
    $amp = "$scratch/install_amp"; $attempts = "$scratch/fb/installamp-attempts";
    // the default paths of the deferred install, never the real /installamp of this machine
    $s2p = "$scratch/sip2pjsip"; $s2pLog = "$scratch/s2p.log";
    $hooks = "$scratch/post-install-amp"; $hooksLog = "$scratch/hooks.log";
    $GLOBALS['g_installamp'] = array('marker' => $marker, 'install_amp' => $amp, 'log' => $ampOut,
        'attempts' => $attempts, 'max' => 3, 'sip2pjsip' => $s2p, 'post_install_amp' => $hooks);
    file_put_contents($s2p, "#!/bin/sh\nprintf 'S2P %s\\n' \"\$*\" >> ".escapeshellarg($s2pLog)."\nexit \${S2P_RC:-0}\n");
    chmod($s2p, 0755);
    // post-install-amp runner of tlaniaPBX (F1): logs its argv and whether sip2pjsip already ran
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
    // stored chan_sip devices are converted after a deferred install_amp too (T4.5, %posttrans path)
    check(read_log($s2pLog) === "S2P --upgrade\n", 'after a successful deferred install_amp: sip2pjsip --upgrade runs once');
    // the post-install-amp hooks of tlaniaPBX (SSO file of tlania-pbx, F1) run as root after it
    check(read_log($hooksLog) === "HOOKS \nafter-s2p\n",
        'after a successful deferred install_amp: post-install-amp runs once, without arguments, after sip2pjsip');
    check(strpos((string)@file_get_contents($ampOut), 'hooks output') !== FALSE, 'post-install-amp output kept in the install log');
    @unlink($ampLog); @unlink($s2pLog); @unlink($hooksLog); touch($marker); putenv('AMP_RC=1');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === FALSE && file_exists($marker), 'failed install_amp keeps the marker (retried on the next boot)');
    check(!file_exists($s2pLog), 'failed install_amp: sip2pjsip is not run');
    check(!file_exists($hooksLog), 'failed install_amp: post-install-amp is not run');
    // a failing runner never blocks the first boot
    @unlink($s2pLog); @unlink($hooksLog); touch($marker); putenv('AMP_RC=0'); putenv('HOOKS_RC=4');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && read_log($hooksLog) !== '',
        'a failing post-install-amp does not fail the deferred install'); putenv('HOOKS_RC');
    // an older tlaniaPBX without the runner: install as before
    $GLOBALS['g_installamp']['post_install_amp'] = "$scratch/no-such-runner";
    @unlink($hooksLog); touch($marker);
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && !file_exists($hooksLog), 'no post-install-amp runner: install as before');
    $GLOBALS['g_installamp']['post_install_amp'] = $hooks;
    @unlink($s2pLog); @unlink($hooksLog);
    // a failing converter never blocks the first boot (it reports through its own notice)
    @unlink($s2pLog); touch($marker); putenv('AMP_RC=0'); putenv('S2P_RC=3');
    ob_start(); $r = action_installTlaniaPBX('en', $marker, $amp, $ampOut); ob_end_clean();
    check($r === TRUE && !file_exists($marker) && read_log($s2pLog) === "S2P --upgrade\n",
        'a failing sip2pjsip --upgrade does not fail the deferred install'); putenv('S2P_RC');
    touch($marker);
    @unlink($ampLog); putenv('AMP_RC=0');
    ob_start(); $r = action_installTlaniaPBX('en;touch /x', $marker, $amp, $ampOut); ob_end_clean();
    check(strpos(read_log($ampLog), "--language=en\n") !== FALSE, 'an invalid language falls back to en');

    // bounded retry: every failure is counted; after 3 the boot no longer runs install_amp
    // (the marker stays for the administrator) and a success clears the counter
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

    // --cli init and --init stop (FALSE, exit 1) when the deferred install_amp fails: no password
    // is applied and tlania-firstboot keeps its markers for the next boot
    $GLOBALS['langs'] = array('ipbxLang' => 'en');
    // a JWT secret already present: nothing to save (saving chowns to asterisk, root only)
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
    // installed system (passwords already set): both used to go on to die() with exit 0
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
// --cli init (answers file of first boot) does the first-boot work of --init too
$cliInit = substr($src, strpos($src, 'case "init":'), 1500);
check(strpos($src, "'post_install_amp' => '/usr/libexec/tlaniapbx/post-install-amp'") !== FALSE,
    'the post-install-amp runner of tlaniaPBX is /usr/libexec/tlaniapbx/post-install-amp');
check(strpos($cliInit, 'action_installTlaniaPBX(') !== FALSE, '--cli init runs the deferred install_amp');
check(strpos($cliInit, 'generate_self_signed_with_extended_key_usage()') !== FALSE,
    '--cli init creates the self-signed certificate like --init');

// ------------------- F2: a spool shell script may remove itself (tlania-webmail-config does)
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

// ---------------------------------------------------------------- result
if ($failures == 0) {
    rm_tree($scratch);
    print "OK\n";
    exit(0);
}
print "$failures check(s) failed; scratch kept in $scratch\n";
exit(1);
