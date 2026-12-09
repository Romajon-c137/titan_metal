const editor = document.querySelector('#contact-editor');
const form = editor.querySelector('form');
const vcard = document.querySelector('#contact-vcard');

function openContactEditor(name = '', phone = '') {
  const editing = phone !== '';
  editor.querySelector('h2').textContent = editing ? 'Изменить контакт' : 'Добавить контакт';
  editor.querySelector('.error')?.remove();
  form.elements.namedItem('name').value = name;
  form.elements.phone.value = phone;
  form.elements.phone.readOnly = editing;
  form.elements.edit.disabled = !editing;
  vcard.hidden = !editing;
  if (editing) vcard.href = '/staff/?action=vcard&phone=' + encodeURIComponent(phone);
  editor.showModal();
}

document.querySelector('#add-contact').addEventListener('click', () => openContactEditor());
document.querySelector('#close-contact').addEventListener('click', () => editor.close());
for (const contact of document.querySelectorAll('.contact-entry')) {
  contact.addEventListener('click', () => openContactEditor(contact.dataset.name, contact.dataset.phone));
}
if (editor.hasAttribute('data-error')) editor.showModal();
