<?php if (empty($contactsPage)) { http_response_code(404); exit; } ?>
<main class="contacts-page">
 <h1>Контакты</h1>
 <button type="button" class="button primary add-contact" id="add-contact">+ Добавить контакт</button>
 <?php if ($contacts): ?>
 <ul class="contact-list">
  <?php foreach ($contacts as $contact): ?>
   <li><button type="button" class="contact-entry" data-phone="<?=h($contact['phone'])?>" data-name="<?=h($contact['name'])?>">
    <strong><?=h($contact['name'])?></strong><span><?=h($contact['phone'])?></span>
   </button></li>
  <?php endforeach; ?>
 </ul>
 <?php endif; ?>
 <dialog class="contact-dialog" id="contact-editor" aria-labelledby="contact-editor-title" <?= $contactError!=='' ? 'data-error' : '' ?>>
  <h2 id="contact-editor-title"><?= $editing ? 'Изменить контакт' : 'Добавить контакт' ?></h2>
  <form method="post" action="/staff/?action=save-contact">
   <input type="hidden" name="csrf" value="<?=h($_SESSION['csrf'])?>">
   <input type="hidden" name="edit" value="1" <?= $editing ? '' : 'disabled' ?>>
   <?php if ($contactError !== ''): ?><p class="error" role="alert"><?=h($contactError)?></p><?php endif; ?>
   <label>Имя<input name="name" value="<?=h($contactInput['name'] ?? '')?>" required maxlength="80" autofocus></label>
   <label>Номер телефона<input name="phone" type="tel" value="<?=h($contactInput['phone'] ?? '')?>" required maxlength="32" <?= $editing ? 'readonly' : '' ?>></label>
   <div class="contact-dialog-actions">
    <a class="button quiet" id="contact-vcard" <?= $editing ? 'href="/staff/?action=vcard&amp;phone='.h(rawurlencode($contactInput['phone'] ?? '')).'"' : 'hidden' ?>>В телефон</a>
    <button type="button" class="button quiet" id="close-contact">Отмена</button>
    <button class="button primary">Сохранить</button>
   </div>
  </form>
 </dialog>
</main>
<script defer src="/staff/contacts.js?v=<?=h($staffRevision)?>"></script>
