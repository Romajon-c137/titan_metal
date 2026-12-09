const loadedRevision = document.currentScript.dataset.revision;
let checkingRevision = false;

async function checkPortalRevision() {
  if (document.hidden || checkingRevision) return;
  if (document.querySelector('dialog[open], form:focus-within')) return;
  if ([...document.querySelectorAll('audio')].some(audio => !audio.paused)) return;

  checkingRevision = true;
  try {
    const response = await fetch('/staff/?action=revision', {cache: 'no-store'});
    if (!response.ok) return;
    const revision = await response.text();
    if (/^[a-f0-9]{64}$/.test(revision) && revision !== loadedRevision &&
        !document.hidden && !document.querySelector('dialog[open], form:focus-within') &&
        ![...document.querySelectorAll('audio')].some(audio => !audio.paused)) {
      location.reload();
    }
  } catch {
    // The next check can retry after the connection recovers.
  } finally {
    checkingRevision = false;
  }
}

setInterval(checkPortalRevision, 20000);
document.addEventListener('visibilitychange', checkPortalRevision);
window.addEventListener('online', checkPortalRevision);
