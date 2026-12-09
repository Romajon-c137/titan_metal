<?php
function staff_number(string $number): string {
    if(preg_match('/^[0-9]{9}$/',$number)) return '0'.$number;
    if(preg_match('/^\+?996([0-9]{9})$/',$number,$m)) return '0'.$m[1];
    return $number;
}
function staff_external_number(string $number): string {
    if (!preg_match('/^\+?[0-9]{7,15}$/D', $number)) return '';
    return ltrim(staff_number($number), '+');
}

function staff_callback_index(array $groups): array {
    $callbacks = [];
    foreach ($groups as $id => $legs) {
        $incomingNumber = '';
        foreach ($legs as $leg) {
            if (str_starts_with($leg['channel'], 'PJSIP/MEGACOM-')) {
                $incomingNumber = staff_external_number($leg['cnum'] ?: $leg['src']);
                if ($incomingNumber !== '') break;
            }
        }
        foreach ($legs as $leg) {
            if ($leg['disposition'] !== 'ANSWERED' || (int)$leg['billsec'] <= 0) continue;
            if (preg_match('~^PJSIP/(2[0-9]{2})[-/]~', $leg['channel'], $agent)
                && str_starts_with($leg['dstchannel'], 'PJSIP/MEGACOM-')) {
                $number = staff_external_number($leg['dst']);
            } elseif (preg_match('~^PJSIP/(2[0-9]{2})[-/]~', $leg['dstchannel'], $agent)) {
                $number = $incomingNumber ?: staff_external_number($leg['cnum'] ?: $leg['src']);
            } else {
                continue;
            }
            if ($number === '') continue;
            $callbacks[$number][] = [
                'date' => $leg['calldate'], 'employee' => $agent[1], 'id' => (string)$id,
            ];
        }
    }
    return $callbacks;
}

function staff_find_callback(array $callbacks, string $number, string $date, string $id): ?array {
    $resolved = null;
    foreach ($callbacks[staff_external_number($number)] ?? [] as $callback) {
        if ($callback['id'] !== $id && $callback['date'] > $date
            && ($resolved === null || [$callback['date'], $callback['id']] < [$resolved['date'], $resolved['id']])) {
            $resolved = $callback;
        }
    }
    return $resolved;
}

function staff_is_assistant_leg(array $leg): bool {
    return trim($leg['src'] ?? '') === '333'
        || trim($leg['dst'] ?? '') === '333'
        || trim($leg['cnum'] ?? '') === '333'
        || str_starts_with($leg['channel'] ?? '', 'PJSIP/titan-eleven-')
        || str_starts_with($leg['dstchannel'] ?? '', 'PJSIP/titan-eleven-');
}

function staff_calls(array $rows, string $extension, bool $allCalls = false, array $laterRows = []): array {
    $groups=[];$result=[];
    foreach($rows as $r) $groups[$r['linkedid'] ?: $r['uniqueid']][]=$r;
    $callbackGroups = $groups;
    foreach ($laterRows as $row) $callbackGroups[$row['linkedid'] ?: $row['uniqueid']][] = $row;
    foreach ($callbackGroups as $id => $legs) {
        foreach ($legs as $leg) {
            if (staff_is_assistant_leg($leg)) {
                unset($groups[$id], $callbackGroups[$id]);
                break;
            }
        }
    }
    $callbacks = staff_callback_index($callbackGroups);
    foreach($groups as $id=>$legs) {
        $group=false;$inbound=false;$ownOrigin=false;$ownAnswered=false;$anyAnswer=false;$direct=false;$seconds=0;$number='';$date='';$files=[];$firstLeg=null;$originExtension='';$answeringExtension='';$providerCaller='';
        foreach($legs as $r) {
            if($firstLeg===null || $r['calldate']<$date || ($r['calldate']===$date && $r['uniqueid']===$id)) {
                $firstLeg=$r;$date=$r['calldate'];
            }
            $group=$group || $r['dst']==='600' || $r['dcontext']==='sticky-inbound';
            $inbound=$inbound || $r['did']!=='' || str_starts_with($r['channel'],'PJSIP/MEGACOM-');
            if($providerCaller==='' && str_starts_with($r['channel'],'PJSIP/MEGACOM-')) {
                $candidate=$r['cnum'] ?: $r['src'];
                if(preg_match('/^\+?[0-9]{7,15}$/',$candidate)) $providerCaller=$candidate;
            }
            $origin=preg_match('~^PJSIP/'.preg_quote($extension,'~').'[-/]~',$r['channel'])===1;
            if($allCalls && preg_match('~^PJSIP/(2[0-9]{2})-~',$r['channel'],$originMatch)) {
                $origin=true;
                if($originExtension==='') $originExtension=$originMatch[1];
            }
            $ownOrigin=$ownOrigin || $origin;
            $agentAnswer=$r['disposition']==='ANSWERED' && (int)$r['billsec']>0 && preg_match('~^PJSIP/(2[0-9]{2})-~',$r['dstchannel'],$m);
            if($agentAnswer) { $anyAnswer=true;$answeringExtension=$m[1];if($allCalls || $m[1]===$extension) {$ownAnswered=true;$seconds=max($seconds,(int)$r['billsec']);} }
            if($origin) { $seconds=max($seconds,(int)$r['billsec']);if(!$allCalls || $number==='') $number=$r['dst']; }
            $direct=$direct || $r['dst']===$extension;
            if(!empty($r['recordingfile'])) $files[]=[$r['recordingfile'],$r['calldate']];
        }
        $outside=$inbound && !$anyAnswer && (substr($date,11,5)<'09:00');
        $missed=$inbound && ($group || $outside) && !$anyAnswer;
        $own=$allCalls || $ownOrigin || $ownAnswered || (!$group && $direct);
        if(!$own && !$missed) continue;
        if(!$ownOrigin || ($allCalls && $inbound)) foreach($legs as $r) {
            $candidate=$r['cnum'] ?: $r['src'];
            if(preg_match('/^\+?[0-9]{7,15}$/',$candidate)) {$number=$candidate;break;}
            if($number==='' && preg_match('/^2[0-9]{2}$/',$candidate)) $number=$candidate;
        }
        $number=staff_number($inbound && $providerCaller!==''?$providerCaller:$number);
        $resolved=$inbound && !$anyAnswer ? staff_find_callback($callbacks,$number,$date,(string)$id) : null;
        $showInMissedTabs=$missed && ($allCalls || !$resolved);
        if($resolved) {
            // Completed group items belong only to the employee who returned the call.
            if(!$allCalls && $resolved['employee']!==$extension) continue;
            $own=true;$missed=false;
        }
        $answered=$ownAnswered || ($ownOrigin && $seconds>0);
        $outgoing=$ownOrigin && (!$allCalls || !$inbound);
        $from=$outgoing?($allCalls?$originExtension:$extension):($number ?: 'Номер скрыт');
        $to=$outgoing?($number ?: 'Номер скрыт'):$extension;
        if($allCalls && !$outgoing) {
            $to=$answeringExtension ?: ($group ? '600' : staff_number($firstLeg['dst']));
        }
        $staffMember = $resolved['employee'] ?? ($outgoing
            ? ($allCalls ? $originExtension : $extension)
            : (($allCalls || $ownAnswered) ? $answeringExtension : ''));
        $recordings=($allCalls || $ownOrigin || $ownAnswered || (!$group && $direct))?$files:[];
        $result[]=['id'=>(string)$id,'from'=>$from,'to'=>$to,'internal'=>!$inbound && (bool)preg_match('/^2[0-9]{2}$/',$number),'date'=>$date,'number'=>$number ?: 'Номер скрыт','seconds'=>$seconds,'own'=>$own,'shared'=>$showInMissedTabs && !$outside,'afterhours'=>$showInMissedTabs && $outside,'direction'=>$outgoing?'Исходящий':'Входящий','status'=>$resolved?'Перезвонили':($answered?'Отвечен':($missed?($outside?'Вне рабочего времени':'Пропущен группой'):'Без ответа')),'resolved_at'=>$resolved['date']??null,'callback_id'=>$resolved['id']??null,'staff_member'=>$staffMember,'recordings'=>$recordings];
    }
    usort($result,fn($a,$b)=>strcmp($b['date'],$a['date']));
    return $result;
}
function staff_recording_path(array $call): ?string {
    foreach($call['recordings']??[] as [$file,$date]) {
        // CDR filenames never authorize arbitrary paths, even for an owned call.
        $basename=basename($file);if($basename!==$file || !preg_match('/\.(wav|mp3|gsm|ogg)$/i',$basename))continue;
        $day=date('Y/m/d',strtotime($date));
        foreach(['/var/spool/asterisk/'.$day.'/'.$basename,'/var/spool/asterisk/monitor/'.$day.'/'.$basename,'/var/spool/asterisk/monitor/'.$basename] as $candidate) {
            $real=realpath($candidate);
            if($real && str_starts_with($real,'/var/spool/asterisk/') && is_file($real)) return $real;
        }
    }
    return null;
}
