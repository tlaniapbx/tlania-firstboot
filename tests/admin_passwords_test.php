<?php
/*
 * Behavioral tests for issabel-admin-passwords:
 *  - --cli mode reports status on stdout and never runs dialog(1);
 *  - MariaDB scripts go to the "mariadb" client when present (falling back
 *    to "mysql"), with the root password in MYSQL_PWD and never in argv;
 *  - manager.conf (and every other rewritten file) is replaced atomically:
 *    temporary file in the same directory + rename(), mode/owner kept.
 *
 * Run: php tests/admin_passwords_test.php
 * Optional: ADMIN_PASSWORDS=/path/to/issabel-admin-passwords to test another
 * copy (an older copy without the ISSABEL_HELPER_NO_MAIN guard is loaded
 * function by function so its failures show up as FAIL lines).
 * Prints PASS/FAIL per check and exits 1 when any check fails. Scratch state
 * lives in a private directory under the system temporary directory (honours
 * TMPDIR); it is removed on success and kept (path printed) on failure.
 */

error_reporting(E_ALL);
ini_set('display_errors', 'stderr');

define('ISSABEL_HELPER_NO_MAIN', TRUE);

$REPO = dirname(__DIR__);
$SCRIPT = getenv('ADMIN_PASSWORDS') ?: "$REPO/issabel-admin-passwords";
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
        $d = $base.'/issabel-admin-passwords-test.'.bin2hex(random_bytes(6));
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

// Shell stub that records its argv, MYSQL_PWD and stdin, then succeeds.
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
if (strpos($src, 'ISSABEL_HELPER_NO_MAIN') !== FALSE) {
    eval('?>'.$src);
} else {
    // Older copy: no main guard. Load only the function definitions.
    $pos = strpos($src, "\nfunction ");
    $body = substr($src, $pos);
    $body = preg_replace('/\?>\s*$/', '', $body);
    define('BACKTITLE', 'Issabel password configuration');
    define('REGEXP_VALID_PASSWORD', '/^([a-zA-Z0-9 .@=_!-]+)$/');
    eval($body);
}

$scratch = make_scratch();
$bin = "$scratch/bin";
$binMysqlOnly = "$scratch/bin-mysql-only";
$spool = "$scratch/spool";
$etc = "$scratch/etc";
foreach (array($bin, $binMysqlOnly, $spool, $etc) as $d) mkdir($d, 0700);

$PASSWD_PATH = array("$etc/issabel.conf");
$GLOBALS['PASSWD_PATH'] = $PASSWD_PATH;
$GLOBALS['g_mysql_running'] = TRUE;     // never touch systemctl
$ROOTPW = 'Root.Secret_pw-42';
file_put_contents("$etc/issabel.conf", "mysqlrootpwd=$ROOTPW\n");

write_stub("$bin/mariadb", "$scratch/mariadb.log");
write_stub("$bin/mysql", "$scratch/mysql.log");
write_stub("$bin/dialog", "$scratch/dialog.log");
write_stub("$binMysqlOnly/mysql", "$scratch/mysql-only.log");
$oldPath = getenv('PATH');
putenv("PATH=$bin");

// ------------------------------------------- 1+2: --cli and the SQL client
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

// fallback to mysql when mariadb is not installed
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

// ------------------------------------------- 3: atomic manager.conf writes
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

// first-boot placeholder replacement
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

// regexp-driven updates (amportal.conf style) also go through rename
$amp = "$etc/amportal.conf";
file_put_contents($amp, "AMPDBUSER=root\nAMPMGRPASS=old\nX=1\n");
$inodeBefore = fileinode($amp);
$ok = function_exists('apply_file_updates')
    && apply_file_updates(array(array($amp, 'AMPMGRPASS=', 'AMPMGRPASS=new')), 'new');
clearstatcache();
check($ok && file_get_contents($amp) === "AMPDBUSER=root\nAMPMGRPASS=new\nX=1\n"
    && fileinode($amp) !== $inodeBefore, 'regexp file update is atomic');

// /etc/issabel.conf is created 0600 from the start; a symlink is kept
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

// ---------------------------------------------------------------- result
if ($failures == 0) {
    rm_tree($scratch);
    print "OK\n";
    exit(0);
}
print "$failures check(s) failed; scratch kept in $scratch\n";
exit(1);
