<?php
function staff_contact_phone(string $input): string {
    $number = preg_replace('/[\s().-]+/u', '', trim($input));
    if (!preg_match('/^\+?[0-9]{7,15}$/D', $number ?? '')) {
        return '';
    }
    $local = staff_number($number);
    return preg_match('/^0[0-9]{9}$/D', $local) ? '+996'.substr($local, 1) : '+'.ltrim($number, '+');
}

function staff_save_contact(PDO $db, array $input): string {
    $phone = staff_contact_phone((string)($input['phone'] ?? ''));
    $name = trim((string)($input['name'] ?? ''));
    if ($phone === '' || !preg_match('/^[^\p{C}]{1,80}$/uD', $name)) {
        return 'Введите имя (до 80 символов) и действительный номер телефона.';
    }

    if (isset($input['edit'])) {
        $query = $db->prepare('UPDATE staff_contacts SET name=? WHERE phone=?');
        $query->execute([$name, $phone]);
        return '';
    }

    try {
        $query = $db->prepare('INSERT INTO staff_contacts (phone, name) VALUES (?, ?)');
        $query->execute([$phone, $name]);
    } catch (PDOException $exception) {
        if (($exception->errorInfo[1] ?? null) === 1062) {
            return 'Этот номер уже есть в общей книге. Найдите его и нажмите «Изменить».';
        }
        throw $exception;
    }
    return '';
}

function staff_contact_names(PDO $db, array $calls): array {
    $phones = array_values(array_unique(array_filter(array_map(
        static fn($call) => staff_contact_phone($call['number']), $calls
    ))));
    if (!$phones) {
        return [];
    }
    $names = [];
    foreach (array_chunk($phones, 1000) as $batch) {
        $placeholders = implode(',', array_fill(0, count($batch), '?'));
        $query = $db->prepare("SELECT phone, name FROM staff_contacts WHERE phone IN ($placeholders)");
        $query->execute($batch);
        $names += $query->fetchAll(PDO::FETCH_KEY_PAIR);
    }
    return $names;
}

function staff_vcard_line(string $line): string {
    $folded = '';
    while (strlen($line) > 75) {
        $part = mb_strcut($line, 0, 75, 'UTF-8');
        $folded .= $part."\r\n";
        $line = ' '.substr($line, strlen($part));
    }
    return $folded.$line."\r\n";
}

function staff_download_contacts(PDO $db): void {
    $phone = (string)($_GET['phone'] ?? '');
    $query = $phone === ''
        ? $db->prepare('SELECT phone, name FROM staff_contacts ORDER BY name, phone')
        : $db->prepare('SELECT phone, name FROM staff_contacts WHERE phone=?');
    $query->execute($phone === '' ? [] : [$phone]);
    $contact = $query->fetch(PDO::FETCH_ASSOC);
    if (!$contact) {
        http_response_code(404);
        exit('Контакты не найдены.');
    }

    header('Content-Type: text/vcard; charset=utf-8');
    header('Content-Disposition: attachment; filename="'.($phone === '' ? 'staff-contacts' : 'contact').'.vcf"');
    do {
        $name = strtr($contact['name'], ['\\' => '\\\\', ';' => '\\;', ',' => '\\,']);
        echo "BEGIN:VCARD\r\nVERSION:3.0\r\n", staff_vcard_line('FN:'.$name),
            staff_vcard_line('N:'.$name.';;;;'), 'TEL;TYPE=VOICE:'.$contact['phone']."\r\nEND:VCARD\r\n";
    } while ($contact = $query->fetch(PDO::FETCH_ASSOC));
    exit;
}
