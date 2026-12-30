import { decodeSignal, MAX_FILE, MEMORY_LIMIT } from './protocol.mjs?v=2';
import { TransferPeer } from './peer.mjs?v=2';
import { DiskSink } from './receive-sink.mjs?v=2';

const $ = id => document.getElementById(id);
const supported = isSecureContext && typeof RTCPeerConnection === 'function' && !!globalThis.crypto?.subtle;
const diskSupported = isSecureContext && typeof window.showSaveFilePicker === 'function';
let peer, received, objectUrl, role, verified = false, busy = false, pending = false, ready = false, generation = 0;
let choosingDestination = false;
const format = bytes => {
  const power = bytes ? Math.min(5, Math.floor(Math.log(bytes) / Math.log(1024))) : 0;
  return `${(bytes / 1024 ** power).toFixed(power ? 2 : 0)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'][power]} (${bytes.toLocaleString()} bytes)`;
};
function status(text, error = false) { $('status').textContent = text; $('status').dataset.error = String(error); }
function releaseFile() {
  if (objectUrl) URL.revokeObjectURL(objectUrl);
  objectUrl = undefined;
  received = undefined;
  $('save').disabled = true;
}
function controls() {
  const active = peer && !peer.closed;
  $('create').disabled = !supported || !!active || busy;
  $('join').disabled = !supported || !!active || busy;
  $('stun').disabled = !!active || busy;
  $('connect').disabled = !active || role !== 'sender' || !peer.offer || !!peer.answer || busy;
  $('verified').disabled = !ready || !active || verified;
  $('file').disabled = !active || role !== 'sender' || !verified || pending;
  $('send').disabled = $('file').disabled || !$('file').files.length;
  $('accept').disabled = !active || role !== 'receiver' || !verified || !pending || peer.pending?.phase !== 'offered' || choosingDestination;
  $('disk').disabled = !diskSupported || choosingDestination || !!(active && peer.pending && peer.pending.phase !== 'offered');
  $('cancel').disabled = !active;
}
function update(event) {
  if (event.kind === 'connection') status(`Connection: ${event.state}.`);
  if (event.kind === 'ready') {
    ready = true;
    $('check').textContent = event.check;
    status('Connected. Compare the pairing check before transferring files.');
  } else if (event.kind === 'incoming' || event.kind === 'offered') {
    pending = true;
    $('progress').value = 0;
    $('file-info').textContent = `${event.kind === 'incoming' ? 'Incoming' : 'Offered'}: ${event.name}\n${format(event.size)}`;
    status(event.kind === 'incoming' ? 'Review the file details, verify pairing, then accept. Cancel disconnects without receiving the file.' : 'Waiting for the receiver to accept.');
  } else if (event.kind === 'progress') {
    $('progress').value = event.size ? event.bytes / event.size : 0;
    status(`${event.direction}: ${format(event.bytes)} of ${format(event.size)}.`);
  } else if (event.kind === 'waiting') status('All bytes queued. Waiting for the receiver’s acknowledgement.');
  else if (event.kind === 'received') {
    releaseFile();
    received = event;
    pending = false;
    $('progress').value = 1;
    $('save').disabled = event.saved;
    status(event.saved ? 'File received and the destination save completed.' : 'File received in this browser. Use Save received file to download it.');
  } else if (event.kind === 'sent') {
    pending = false;
    $('progress').value = 1;
    status('Receiver acknowledged complete receipt. In direct-to-disk mode, this includes completing the destination save.');
  } else if (event.kind === 'cleanup-warning') {
    status(event.reason, true);
  } else if (event.kind === 'closed') {
    ready = false;
    pending = false;
    verified = false;
    $('verified').checked = false;
    $('check').textContent = 'Connection closed';
    $('invite').value = '';
    $('answer').value = '';
    $('copy-invite').disabled = true;
    $('copy-answer').disabled = true;
    status(event.reason, true);
    // A fully received file remains saveable until Clear, the next acceptance or page exit.
  }
  controls();
}
async function action(work) {
  const current = generation;
  busy = true;
  controls();
  try { await work(current); }
  catch (error) { if (current === generation) { peer?.close(error.message); status(error.message, true); } }
  finally { if (current === generation) { busy = false; controls(); } }
}
function newPeer(nextRole) {
  role = nextRole;
  const current = generation;
  peer = new TransferPeer(event => { if (current === generation) update(event); }, { stun: $('stun').checked });
  return peer;
}
function reset() {
  generation++;
  peer?.close();
  peer = undefined;
  releaseFile();
  role = undefined;
  verified = busy = pending = ready = choosingDestination = false;
  for (const id of ['incoming', 'invite', 'reply', 'answer', 'file']) $(id).value = '';
  $('verified').checked = false;
  $('check').textContent = 'Available when connected';
  $('copy-status').textContent = '';
  $('file-info').textContent = 'No file offered.';
  $('progress').value = 0;
  $('copy-invite').disabled = $('copy-answer').disabled = true;
  status('Create an invite or open one to begin.');
  controls();
}
$('create').onclick = () => action(async current => {
  status('Discovering connection candidates…');
  const code = await newPeer('sender').invite();
  if (current !== generation) return;
  const link = new URL(location.pathname, location.origin);
  link.hash = `invite=${code}`;
  $('invite').value = link.href;
  $('copy-invite').disabled = false;
  status('Invite ready. Send it privately, then paste the receiver’s reply code.');
});
$('join').onclick = () => action(async current => {
  const offer = decodeSignal($('incoming').value);
  if (offer.type !== 'offer') throw Error('Paste the sender’s invite, not a reply code.');
  if (offer.stun !== $('stun').checked) throw Error(`This invite ${offer.stun ? 'uses' : 'does not use'} public STUN. Match the checkbox before creating the reply.`);
  status('Preparing reply and discovering connection candidates…');
  const code = await newPeer('receiver').join(offer);
  if (current !== generation) return;
  $('answer').value = code;
  $('copy-answer').disabled = false;
  $('incoming').value = '';
  status('Reply ready. Send this code back to the sender.');
});
$('connect').onclick = () => action(async () => {
  await peer.connect(decodeSignal($('reply').value));
  $('reply').value = '';
  status('Connecting directly to the receiver…');
});
$('verified').onchange = () => {
  try { peer.confirm(); verified = true; controls(); }
  catch (error) { status(error.message, true); }
};
$('file').onchange = () => {
  const file = $('file').files[0];
  if (file?.size > MAX_FILE) { $('file').value = ''; status('File size exceeds this browser’s safe byte-counter range.', true); }
  controls();
};
$('send').onclick = () => { try { peer.offerFile($('file').files[0]); } catch (error) { status(error.message, true); } };
$('accept').onclick = async () => {
  const selectedPeer = peer, selected = peer?.pending, current = generation;
  let sink;
  try {
    if (!selected || !verified || selected.phase !== 'offered') throw Error('Verify pairing before accepting a file.');
    choosingDestination = true;
    controls();
    if ($('disk').checked && diskSupported) {
      // Call the picker directly inside this user gesture, before any await.
      const handle = await window.showSaveFilePicker({ suggestedName: selected.name });
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
      status('Preparing the selected destination…');
      sink = new DiskSink(await handle.createWritable({ keepExistingData: false }));
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) { await sink.abort(); return; }
    } else if (selected.size > MEMORY_LIMIT) throw Error('Files larger than 100 MiB need direct-to-disk receiving in a supported desktop Chrome or Edge browser.');
    releaseFile();
    selectedPeer.accept(sink);
  } catch (error) {
    await sink?.abort().catch(() => {});
    if (current === generation && selectedPeer === peer && !selectedPeer.closed)
      status(error.name === 'AbortError' ? 'Destination selection cancelled. No transfer started; choose Accept to retry.' : `Cannot receive: ${error.message}`, error.name !== 'AbortError');
  } finally {
    if (current === generation && selectedPeer === peer) { choosingDestination = false; controls(); }
  }
};
$('cancel').onclick = () => peer?.close('Transfer cancelled and connection closed. Incomplete memory data was discarded; pending destination writes will be aborted where possible.');
$('reset').onclick = reset;
for (const [button, field] of [['copy-invite', 'invite'], ['copy-answer', 'answer']]) $(button).onclick = async () => {
  try { await navigator.clipboard.writeText($(field).value); $('copy-status').textContent = 'Copied. Share privately with your intended peer.'; }
  catch { $('copy-status').textContent = 'Clipboard unavailable. Select and copy the text manually.'; $(field).focus(); $(field).select(); }
};
$('save').onclick = () => {
  if (!received?.blob) return;
  if (objectUrl) URL.revokeObjectURL(objectUrl);
  objectUrl = URL.createObjectURL(received.blob);
  const link = document.createElement('a');
  link.href = objectUrl;
  link.download = received.name;
  link.click();
};
$('disk').checked = diskSupported;
$('disk').disabled = !diskSupported;
$('disk-help').textContent = diskSupported
  ? 'Direct-to-disk is available. Accept opens a destination picker; file data is written incrementally without keeping the whole file in memory. Browser and filesystem capacity still apply.'
  : 'Direct-to-disk is unavailable here. This browser can receive up to 100 MiB into memory; use supported desktop Chrome or Edge to receive larger files.';
// Fragments are not sent in HTTP requests. Remove from browser history immediately;
// do not create any peer connection or contact STUN merely by opening an invite.
function loadInvite() {
  const fragment = location.hash;
  if (!fragment) return;
  reset();
  history.replaceState(null, '', location.pathname + location.search);
  if (fragment.startsWith('#invite=') && fragment.length <= 100352) {
    $('incoming').value = fragment;
    status('Invite loaded. Review the network option, then create a reply code.');
  } else status('Invalid invite link. Ask for a fresh invite.', true);
}
loadInvite();
window.addEventListener('hashchange', loadInvite);
if (!supported) {
  status('This tool needs HTTPS (or localhost), WebRTC data channels and Web Crypto in a supported browser.', true);
  for (const id of ['create', 'join', 'connect']) $(id).disabled = true;
}
window.addEventListener('pagehide', () => { reset(); });
