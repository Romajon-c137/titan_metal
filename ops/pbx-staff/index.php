<?php
ini_set('display_errors','0');
header('Cache-Control: no-store');header('X-Content-Type-Options: nosniff');header('X-Frame-Options: DENY');header("Content-Security-Policy: default-src 'none'; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self'; media-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'");
$staffCrmAction = (string)($_GET['action'] ?? '');
$staffCrmToken = $_SERVER['HTTP_X_CRM_STAFF_TOKEN'] ?? '';
$staffCrm = $staffCrmToken !== '';
$staffCrmExtension = '';
$staffCrmAdmin = false;
if ($staffCrm) {
 $expected = trim((string)@file_get_contents('/etc/titan-crm-staff/token'));
 if ($expected === '' || !hash_equals($expected, $staffCrmToken)
     || !in_array($staffCrmAction, ['feed', 'audio', 'callback', 'history', 'save-contact'], true)) {
  http_response_code(403);exit;
 }
 $staffCrmExtension = $_SERVER['HTTP_X_CRM_STAFF_EXTENSION'] ?? '';
 $staffCrmAdmin = ($_SERVER['HTTP_X_CRM_STAFF_ADMIN'] ?? '') === '1';
 if (!$staffCrmAdmin && !preg_match('/^[0-9]{2,8}$/D', $staffCrmExtension)) {
  http_response_code(403);exit;
 }
}
function staff_release_session(): void {
 if (session_status() === PHP_SESSION_ACTIVE) session_write_close();
}
$employeeSessionLifetime=30*86400;
$staffCookie=['secure'=>true,'httponly'=>true,'samesite'=>'Strict','path'=>'/staff/'];
$staffRevision=hash('sha256',implode(':',array_map(
 static fn($file)=>filemtime(__DIR__.'/'.$file).'-'.filesize(__DIR__.'/'.$file),
 ['index.php','calls.php','app.js','style.css','contacts.php','contacts-view.php','contacts.js','live.js']
)));
if(($_GET['action']??'')==='revision'){
 header('Content-Type: text/plain; charset=utf-8');
 echo $staffRevision;exit;
}
if (!$staffCrm) {
session_name('staff_session');
session_save_path('/var/lib/asterisk/staff-sessions');
ini_set('session.use_strict_mode','1');
ini_set('session.gc_maxlifetime',(string)$employeeSessionLifetime);
ini_set('session.gc_probability','1');
ini_set('session.gc_divisor','100');
session_set_cookie_params($staffCookie);
session_start();
}
require '/etc/freepbx.conf';require __DIR__.'/calls.php';require __DIR__.'/contacts.php';date_default_timezone_set('Asia/Bishkek');
$db=FreePBX::Database();
$isStaffApp=str_contains($_SERVER['HTTP_USER_AGENT']??'',' TitanMetalStaff/');
function h($s){return htmlspecialchars((string)$s,ENT_QUOTES|ENT_SUBSTITUTE,'UTF-8');}
function staff_pbx_admin(string $username, ?string $password = null): bool {
 if($username==='' || strlen($username)>190) return false;
 require_once '/var/www/html/admin/libraries/ampuser.class.php';
 $mode=FreePBX::Config()->get('AUTHTYPE');
 if($mode==='usermanager') {
  $admin=new ampuser($username,'usermanager');
  if($admin->id!==null && FreePBX::Userman()->getCombinedGlobalSettingByID($admin->id,'pbx_login')
   && (FreePBX::Userman()->getCombinedGlobalSettingByID($admin->id,'pbx_admin') || $admin->checkSection('*'))
   && ($password===null || $admin->checkPassword($password))) return true;
 }
 if(!in_array($mode,['database','usermanager'],true)) return false;
 $admin=new ampuser($username,'database');
 return $admin->checkSection('*') && ($password===null || $admin->checkPassword($password));
}
if (!$staffCrm) {
$_SESSION['csrf']??=bin2hex(random_bytes(24));$error='';
$action=(string)($_GET['action']??'');
if($_SERVER['REQUEST_METHOD']==='POST' && $action==='') {
 if(!hash_equals($_SESSION['csrf'],(string)($_POST['csrf']??''))) {http_response_code(403);exit('Обновите страницу и повторите действие.');}
 if(isset($_POST['logout'])) {
  $_SESSION=[];session_destroy();
  setcookie(session_name(),'', ['expires'=>time()-3600]+$staffCookie);
  header('Location: /staff/');exit;
 }
 $username=trim((string)($_POST['username']??''));$ip=(string)($_SERVER['REMOTE_ADDR']??'');
 $q=$db->prepare('SELECT COUNT(*) FROM staff_login_failures WHERE ip=? AND attempted_at>NOW()-INTERVAL 15 MINUTE');$q->execute([$ip]);
 if((int)$q->fetchColumn()>=15){http_response_code(429);$error='Слишком много попыток. Повторите через 15 минут.';}
 else {
  $q=$db->prepare('SELECT extension,password_hash FROM staff_accounts WHERE extension=? AND enabled=1');$q->execute([$username]);$account=$q->fetch(PDO::FETCH_ASSOC);
  $hash=$account['password_hash']??'$2y$10$92IXUNpkjO0rOQ5byMi.Ye4oKoEa3Ro9llC/.og/at2uheWG/igi.';
  $password=(string)($_POST['password']??'');
  $staffLogin=password_verify($password,$hash) && $account;
  $adminLogin=false;
  if(!$staffLogin && $password!==''){
   try {$adminLogin=staff_pbx_admin($username,$password);}
   catch(Throwable $e){error_log('Staff PBX authentication: '.$e->getMessage());}
  }
  if($staffLogin || $adminLogin){
   session_regenerate_id(true);
   $_SESSION=['csrf'=>bin2hex(random_bytes(24)),'signed_in'=>time()];
   if($staffLogin){
    $_SESSION['employee']=$account['extension'];
    setcookie(session_name(),session_id(),['expires'=>time()+$employeeSessionLifetime]+$staffCookie);
   }else $_SESSION['pbx_admin']=$username;
   header('Location: '.(($staffLogin || $username==='pbxadmin')?'/staff/':'/staff/?page=contacts'));exit;
  }
  $db->prepare('INSERT INTO staff_login_failures(ip) VALUES(?)')->execute([$ip]);$db->exec('DELETE FROM staff_login_failures WHERE attempted_at<NOW()-INTERVAL 1 DAY');$error='Неверный логин или пароль.';
 }
}
$sessionLifetime=isset($_SESSION['employee'])?$employeeSessionLifetime:28800;
if(isset($_SESSION['signed_in']) && time()-$_SESSION['signed_in']>=$sessionLifetime){
 $_SESSION=['csrf'=>bin2hex(random_bytes(24))];
 session_regenerate_id(true);
}
$employee=(string)($_SESSION['employee']??'');$adminLogin=false;$name='';
if(isset($_SESSION['pbx_admin'])){
 try {$adminLogin=staff_pbx_admin($_SESSION['pbx_admin']);}
 catch(Throwable $e){error_log('Staff PBX authorization: '.$e->getMessage());}
 if($adminLogin) $name=$_SESSION['pbx_admin'];
 else unset($_SESSION['pbx_admin']);
}
if($employee!=='') {
 $q=$db->prepare('SELECT u.name FROM staff_accounts a JOIN users u ON u.extension=a.extension WHERE a.extension=? AND a.enabled=1');$q->execute([$employee]);$name=$q->fetchColumn();
 if($name===false){$_SESSION=[];$employee='';}
}
$signedIn=$employee!=='' || $adminLogin;
$allCalls=$adminLogin && $name==='pbxadmin';
$canViewCalls=$employee!=='' || $allCalls;
} else {
 $action = $staffCrmAction;
 $employee = $staffCrmAdmin ? '' : $staffCrmExtension;
 $allCalls = $staffCrmAdmin;
 $adminLogin = $staffCrmAdmin;
 $name = '';
 if (!$allCalls) {
  $q = $db->prepare('SELECT name FROM users WHERE extension=?');
  $q->execute([$employee]);$name=$q->fetchColumn();
  if ($name === false) {http_response_code(403);exit;}
 }
 $signedIn = $canViewCalls = true;
}
if($adminLogin && !$allCalls && in_array($action,['audio','feed'],true)){http_response_code(403);exit;}
if($action!=='' && !$signedIn){http_response_code(401);header('Content-Type: application/json');echo json_encode(['error'=>'Войдите в кабинет.']);exit;}
$contactsPage=$signedIn && (!$canViewCalls || ($_GET['page']??'')==='contacts' || $action==='save-contact');
$contactError='';
if($action==='vcard') staff_download_contacts($db);
if($action==='save-contact') {
 if($_SERVER['REQUEST_METHOD']!=='POST'){http_response_code(405);header('Allow: POST');exit;}
 $json=($_SERVER['HTTP_ACCEPT']??'')==='application/json';
 if(!$staffCrm && !hash_equals($_SESSION['csrf'],(string)($_POST['csrf']??''))){http_response_code(403);exit('Обновите страницу и повторите действие.');}
 try {
  $contactError=staff_save_contact($db,$_POST);
  if($contactError===''){
   if($json){
    header('Content-Type: application/json; charset=utf-8');
    echo json_encode(['name'=>trim((string)$_POST['name'])],JSON_UNESCAPED_UNICODE);exit;
   }
   header('Location: /staff/?page=contacts',true,303);exit;
  }
  http_response_code(422);
 } catch(Throwable $e) {
  error_log('Staff contact save: '.$e->getMessage());
  http_response_code(500);$contactError='Не удалось сохранить контакт. Попробуйте ещё раз.';
 }
 if($json){
  header('Content-Type: application/json; charset=utf-8');
  echo json_encode(['error'=>$contactError],JSON_UNESCAPED_UNICODE);exit;
 }
}
if($contactsPage) {
 $contacts=$db->query('SELECT phone, name FROM staff_contacts ORDER BY name, phone')->fetchAll(PDO::FETCH_ASSOC);
 $contactInput=$action==='save-contact' ? $_POST : [];
 $editing=isset($contactInput['edit']);
}
if($canViewCalls && $action==='audio') {
 // Select the call by identifier, then authorize ownership using the same rules as the list.
 $id=(string)($_GET['id']??'');if(strlen($id)>80){http_response_code(404);exit;}
 $q=$db->prepare('SELECT * FROM asteriskcdrdb.cdr WHERE linkedid=? OR (linkedid=\'\' AND uniqueid=?)');$q->execute([$id,$id]);
 $owned=staff_calls($q->fetchAll(PDO::FETCH_ASSOC),$employee,$allCalls);$path=null;
 foreach($owned as $call)if($call['id']===$id && $call['own'])$path=staff_recording_path($call);
 if(!$path){http_response_code(404);exit;}
 staff_release_session();$size=filesize($path);$start=0;$end=$size-1;
 $range=$_SERVER['HTTP_RANGE']??'';
 if($range!=='') {
  if(!preg_match('/^bytes=(\d*)-(\d*)$/',$range,$m) || ($m[1]==='' && $m[2]==='')){http_response_code(416);header('Content-Range: bytes */'.$size);exit;}
  if($m[1]==='')$start=max(0,$size-(int)$m[2]);else $start=(int)$m[1];
  if($m[1]!=='' && $m[2]!=='')$end=min($end,(int)$m[2]);
  if($start>$end || $start>=$size){http_response_code(416);header('Content-Range: bytes */'.$size);exit;}
  http_response_code(206);header("Content-Range: bytes $start-$end/$size");
 }
 $types=['wav'=>'audio/wav','mp3'=>'audio/mpeg','ogg'=>'audio/ogg','gsm'=>'audio/gsm'];
 header('Content-Type: '.($types[strtolower(pathinfo($path,PATHINFO_EXTENSION))]??'application/octet-stream'));
 header('Accept-Ranges: bytes');header('Content-Length: '.($end-$start+1));header('Content-Disposition: inline; filename="recording.'.pathinfo($path,PATHINFO_EXTENSION).'"');
 $file=fopen($path,'rb');fseek($file,$start);$left=$end-$start+1;
 while($left>0 && !feof($file) && !connection_aborted()){$chunk=fread($file,min(65536,$left));echo $chunk;$left-=strlen($chunk);}
 fclose($file);exit;
}
if($canViewCalls && in_array($action,['feed','callback','history'],true)) {
 header('Content-Type: application/json; charset=utf-8');
 $callbackOnly=$action==='callback';
 $history=$action==='history';
 $from=(string)($_GET['from']??date('Y-m-d'));$to=(string)($_GET['to']??date('Y-m-d'));
 foreach(['from','to'] as $key){$d=DateTimeImmutable::createFromFormat('!Y-m-d',$$key);if(!$d || $d->format('Y-m-d')!==$$key){http_response_code(400);echo json_encode(['error'=>'Некорректная дата.']);exit;}}
 if($from>$to || (strtotime($to)-strtotime($from))>31*86400){http_response_code(400);echo json_encode(['error'=>'Выберите период не более 31 дня.'],JSON_UNESCAPED_UNICODE);exit;}
 staff_release_session();
 try {
  $fields='calldate,src,dst,cnum,did,channel,dstchannel,dcontext,lastdata,disposition,billsec,linkedid,uniqueid,recordingfile';
  $laterRows = [];
  if($callbackOnly) {
   $id=(string)($_GET['id']??'');
   if($id==='' || strlen($id)>80){http_response_code(404);echo json_encode(['error'=>'Перезвон не найден.'],JSON_UNESCAPED_UNICODE);exit;}
   $q=$db->prepare("SELECT $fields FROM asteriskcdrdb.cdr WHERE linkedid=? OR (linkedid='' AND uniqueid=?) ORDER BY calldate DESC");
   $q->execute([$id,$id]);
   $rows=$q->fetchAll(PDO::FETCH_ASSOC);
  } elseif ($history) {
   $phone = (string)($_GET['phone'] ?? '');
   if (!preg_match('/^\+?[0-9]{2,15}$/D', $phone)) {
    http_response_code(400);echo json_encode(['error'=>'Некорректный номер.'],JSON_UNESCAPED_UNICODE);exit;
   }
   $normalized = ltrim(staff_number($phone), '+');
   $variants = [$phone, $normalized, '+'.$normalized];
   if (preg_match('/^0([0-9]{9})$/D', $normalized, $local)) {
    $variants = array_merge($variants, [$local[1], '996'.$local[1], '+996'.$local[1]]);
   }
   $variants = array_values(array_unique($variants));
   $marks = implode(',', array_fill(0, count($variants), '?'));
   $matching = "(src IN ($marks) OR cnum IN ($marks) OR dst IN ($marks))";
   $q = $db->prepare("SELECT $fields FROM asteriskcdrdb.cdr
     WHERE linkedid IN (SELECT linkedid FROM asteriskcdrdb.cdr WHERE linkedid<>'' AND $matching)
       OR (linkedid='' AND $matching)
     ORDER BY calldate DESC");
   $q->execute(array_merge($variants,$variants,$variants,$variants,$variants,$variants));
   $rows = $q->fetchAll(PDO::FETCH_ASSOC);
  } else {
  $q=$db->prepare("SELECT $fields FROM asteriskcdrdb.cdr WHERE calldate>=? AND calldate<DATE_ADD(?,INTERVAL 1 DAY) ORDER BY calldate DESC");$q->execute([$from.' 00:00:00',$to.' 00:00:00']);$rows=$q->fetchAll(PDO::FETCH_ASSOC);
  // A conversation outside the selected period can resolve a missed call inside it.
  $q=$db->prepare("SELECT $fields FROM asteriskcdrdb.cdr WHERE calldate>=DATE_ADD(?,INTERVAL 1 DAY)
    AND disposition='ANSWERED' AND billsec>0
    AND ((channel REGEXP '^PJSIP/2[0-9]{2}[-/]' AND dstchannel LIKE 'PJSIP/MEGACOM-%')
      OR dstchannel REGEXP '^PJSIP/2[0-9]{2}[-/]')");
  $q->execute([$to.' 00:00:00']);$laterRows=$q->fetchAll(PDO::FETCH_ASSOC);
  }
  $calls=staff_calls($rows,$employee,$allCalls,$laterRows);$visible=[];
  $employeeNames=$db->query('SELECT extension,name FROM users')->fetchAll(PDO::FETCH_KEY_PAIR);
  $employeeNames['600']='Отдел продаж';
  foreach($calls as $c){if($callbackOnly ? (!$c['own'] || $c['status']!=='Отвечен' || $c['seconds']<=0) : ($history ? ltrim(staff_number($c['number']), '+') !== $normalized : (substr($c['date'],0,10)<$from || substr($c['date'],0,10)>$to)))continue;$c['audio']=staff_recording_path($c)!==null;unset($c['recordings']);$c['from_name']=$employeeNames[$c['from']]??null;$c['to_name']=$employeeNames[$c['to']]??null;$c['number_name']=$c['internal']?($employeeNames[$c['number']]??null):null;$c['staff_member_name']=$employeeNames[$c['staff_member']]??null;unset($c['staff_member']);$visible[]=$c;}
  try {
  $contactNames=staff_contact_names($db,$visible);
  foreach($visible as &$call) $call['contact_name']=$contactNames[staff_contact_phone($call['number'])]??null;
  unset($call);
 } catch(Throwable $e){error_log('Staff contact lookup: '.$e->getMessage());}
 if($callbackOnly){
  if(!$visible){http_response_code(404);echo json_encode(['error'=>'Перезвон не найден.'],JSON_UNESCAPED_UNICODE);}
  else echo json_encode($visible[0],JSON_UNESCAPED_UNICODE|JSON_INVALID_UTF8_SUBSTITUTE);
  exit;
 }
 echo json_encode(['employee'=>$employee,'name'=>$name,'all_calls'=>$allCalls,'calls'=>$visible,'updated'=>date('H:i:s')],JSON_UNESCAPED_UNICODE|JSON_INVALID_UTF8_SUBSTITUTE);
 } catch(Throwable $e){error_log('Staff feed: '.$e->getMessage());http_response_code(500);echo json_encode(['error'=>'Не удалось загрузить звонки.'],JSON_UNESCAPED_UNICODE);}
 exit;
}
if($action!=='' && $action!=='save-contact'){http_response_code(404);exit;}
?>
<!doctype html><html lang="ru"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><meta name="theme-color" content="#2563eb"><title><?= $contactsPage ? 'Общие контакты' : 'Записи звонков' ?> · Личный кабинет</title><link rel="stylesheet" href="/staff/style.css?v=<?=h($staffRevision)?>"></head><body<?= $isStaffApp ? ' class="staff-android"' : '' ?>>
<?php if(!$signedIn): ?>
<main class="login-page"><form class="login-card" method="post"><div class="login-mark">☎</div><h1>Личный кабинет</h1><p>Ваши звонки, записи разговоров<br>и общие пропущенные.</p><?php if($error):?><p class="error"><?=h($error)?></p><?php endif?><input type="hidden" name="csrf" value="<?=h($_SESSION['csrf'])?>"><label>Логин или внутренний номер<input name="username" autocomplete="username" autocapitalize="none" placeholder="Введите логин" required maxlength="190"></label><label>Пароль<input type="password" name="password" autocomplete="current-password" placeholder="Введите пароль" required></label><button class="button primary">Войти</button><small>Сотрудники входят с номером и паролем Zoiper. Администраторы — с логином и паролем FreePBX.</small></form></main>
<?php else: ?>
<header class="topbar"><a class="brand" href="/staff/">☎ <span>Титан Метал<small>Личный кабинет</small></span></a><div class="identity"><span><?=h($name)?><?php if($adminLogin): ?><small>Администратор</small><?php endif; ?></span><form method="post" action="/staff/"><input type="hidden" name="csrf" value="<?=h($_SESSION['csrf'])?>"><button class="button quiet" name="logout">Выйти</button></form></div></header>
<nav class="staff-sections" aria-label="Разделы кабинета">
 <?php if ($canViewCalls): ?><a href="/staff/" <?= !$contactsPage ? 'aria-current="page"' : '' ?>>Звонки</a><?php endif; ?>
 <a href="/staff/?page=contacts" <?= $contactsPage ? 'aria-current="page"' : '' ?>>Контакты</a>
</nav>
<?php if($contactsPage): require __DIR__.'/contacts-view.php'; else: ?>
<main id="app" data-csrf="<?=h($_SESSION['csrf'])?>"><p>Загружаем звонки…</p></main><script defer src="/staff/app.js?v=<?=h($staffRevision)?>"></script>
<?php endif; ?>
<script defer src="/staff/live.js?v=<?=h($staffRevision)?>" data-revision="<?=h($staffRevision)?>"></script>
<?php endif?></body></html>
