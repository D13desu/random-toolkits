import { decodeSignal, MAX_FILE, MEMORY_LIMIT, MAX_BATCH_FILES } from './protocol.mjs?v=8';
import { TransferPeer } from './peer.mjs?v=8';
import { DiskSink, MemorySink } from './receive-sink.mjs?v=8';
import { availableQuota, checkQuota, cleanupTemporaryFiles, createTemporarySink } from './temporary-storage.mjs?v=8';
import { directoryBatch } from './batch.mjs?v=8';
import { DEFAULT_TURN_URLS } from './ice-config.mjs?v=8';
import { SignallingClient, parseRoomLink, roomFragment } from './signalling.mjs?v=8';
import { TransferRate, rateLabel, etaLabel } from './rate.mjs?v=8';

const $ = id => document.getElementById(id);
const supported = isSecureContext && typeof RTCPeerConnection === 'function' && !!globalThis.crypto?.subtle;
const directSupported = isSecureContext && typeof window.showSaveFilePicker === 'function';
const temporarySupported = isSecureContext && typeof navigator.storage?.getDirectory === 'function' && typeof navigator.locks?.request === 'function';
const diskSupported = directSupported || temporarySupported;
let peer, received, objectUrl, role, verified = false, busy = false, pending = false, ready = false, generation = 0;
let choosingDestination = false;
let diagnosticText = '';
let batchResults = [];
let signalling;
let identityVerified = false, selectedFiles = [], receiverView = false, autoOfferWanted = false, hasTransfer = false;
let meter, meterTimer;
const automatic = () => $('pair-mode').value === 'automatic';
const format = bytes => {
  const power = bytes ? Math.min(5, Math.floor(Math.log(bytes) / Math.log(1024))) : 0;
  return `${(bytes / 1024 ** power).toFixed(power ? 2 : 0)} ${['B', 'KiB', 'MiB', 'GiB', 'TiB', 'PiB'][power]} (${bytes.toLocaleString()} bytes)`;
};
function status(text, error = false) { $('status').textContent = text; $('status').dataset.error = String(error); }
function connectionStatus(text, error = false) { $('connection-status').textContent = text; $('connection-status').dataset.error = String(error); }
function stopMeter(label = 'Complete') {
  clearInterval(meterTimer); meterTimer = undefined;
  if (meter) { $('speed').textContent = label; $('eta').textContent = ''; }
}
function paintMeter() {
  if (!meter) return;
  const value = meter.read(); $('speed').textContent = rateLabel(value.bytesPerSecond); $('eta').textContent = etaLabel(value.etaSeconds);
}
function measure(event) {
  if (!meter) meter = new TransferRate(event.size);
  meter.add(event.bytes); paintMeter();
  $('transfer-metrics').hidden = false;
  if (!meterTimer) meterTimer = setInterval(paintMeter, 500);
}
function maybeSendSelection() {
  if (!automatic() || !autoOfferWanted || !ready || !verified || role !== 'sender' || !selectedFiles.length || peer?.pending || peer?.batch || peer?.recovering) return;
  autoOfferWanted = false;
  const current = generation, selectedPeer = peer;
  selectedPeer.offerFiles(selectedFiles.slice()).catch(error => {
    if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
    if (selectedPeer.batch?.phase === 'preparing') selectedPeer.close(error.message);
    status(error.message, true); controls();
  });
}
function releaseFile() {
  const previous = received;
  if (objectUrl) URL.revokeObjectURL(objectUrl);
  objectUrl = undefined;
  received = undefined;
  $('save').disabled = true;
  $('discard').disabled = true;
  return Promise.resolve().then(() => previous?.dispose?.()).catch(() => {
    $('storage-status').textContent = 'Temporary-file deletion was not confirmed. Clear unused temporary files after the download has finished.';
  });
}
async function releaseBatch() {
  const previous = batchResults;
  batchResults = [];
  $('received-files').replaceChildren();
  $('discard-batch').disabled = true;
  await Promise.all(previous.map(async entry => {
    if (entry.objectUrl) URL.revokeObjectURL(entry.objectUrl);
    try { await entry.dispose?.(); }
    catch { $('storage-status').textContent = 'Some batch temporary files could not be deleted. Clear unused temporary files after downloads finish.'; }
  }));
}
function saveResult(entry) {
  if (!entry.blob) return;
  entry.objectUrl ||= URL.createObjectURL(entry.blob);
  const link = document.createElement('a');
  link.href = entry.objectUrl; link.download = entry.name; link.click();
}
function addBatchResult(event) {
  const entry = { ...event }, row = document.createElement('li'), label = document.createElement('span');
  label.textContent = `${event.name} — ${format(event.size)} — ${event.saved ? 'destination save completed' : 'received; save required'}`;
  row.append(label);
  if (entry.blob) {
    const save = document.createElement('button'), discard = document.createElement('button');
    save.type = discard.type = 'button'; save.textContent = 'Save file'; discard.textContent = 'Discard copy';
    save.onclick = () => saveResult(entry);
    discard.onclick = async () => {
      save.disabled = discard.disabled = true;
      if (entry.objectUrl) { URL.revokeObjectURL(entry.objectUrl); entry.objectUrl = null; }
      try {
        await entry.dispose?.(); entry.blob = null; entry.dispose = null;
        label.textContent = `${event.name} — received copy discarded`;
      } catch { discard.disabled = false; label.textContent = `${event.name} — deletion unconfirmed; retry discard`;
      } finally { refreshStorageInfo(); }
    };
    row.append(save, discard);
    $('discard-batch').disabled = false;
  }
  batchResults.push(entry); $('received-files').append(row);
}
async function refreshStorageInfo() {
  if (!temporarySupported) return;
  try {
    const estimate = await navigator.storage.estimate(), available = availableQuota(estimate);
    const persistent = await navigator.storage.persisted?.();
    $('storage-info').textContent = `${available === null ? 'Temporary-storage quota is unavailable' : `About ${format(available)} of browser temporary-storage quota is available`}. ${persistent ? 'Persistent storage is allowed.' : 'The browser can evict non-persistent site storage.'} This is not a measurement of free space on your chosen download drive.`;
  } catch { $('storage-info').textContent = 'Browser temporary-storage quota is unavailable in this context.'; }
}
async function clearUnusedTemporaryFiles(reportEmpty = false) {
  try {
    const result = await cleanupTemporaryFiles();
    if (result.removed) $('storage-status').textContent = `Removed ${result.removed} abandoned temporary file(s). Active files in other tabs were preserved.`;
    else if (reportEmpty) $('storage-status').textContent = `No unused temporary files were removed. ${result.busy} active temporary file(s) were protected.`;
  } catch { $('storage-status').textContent = 'Unused temporary files could not be cleared. Browser privacy settings or storage permissions may prevent access.'; }
  await refreshStorageInfo();
}
function controls() {
  const active = peer && !peer.closed;
  const pairing = signalling && !signalling.closed;
  const transferring = !!(peer?.pending || peer?.batch);
  $('create').disabled = !supported || !!active || !!pairing || busy;
  $('join').disabled = !supported || !!active || !!pairing || busy;
  $('pair-mode').disabled = !!active || !!pairing || busy;
  $('signal-key').disabled = !!active || !!pairing || busy;
  $('stun').disabled = !!active || busy;
  for (const id of ['turn', 'turn-urls', 'turn-user', 'turn-password', 'relay-only']) $(id).disabled = !!active || busy;
  $('connect').disabled = !active || role !== 'sender' || !peer.offer || !!peer.answer || busy;
  $('require-verification').disabled = !!active || !!pairing || busy;
  $('verified').disabled = !ready || !active || identityVerified || peer.recovering;
  $('file').disabled = !supported || receiverView || role === 'receiver' || busy || !!pairing || pending || transferring || !!peer?.recovering
    || (!automatic() ? !active || !ready || !verified : !!active && (!ready || !verified));
  $('pick-files').disabled = $('file').disabled;
  $('drop-zone').hidden = selectedFiles.length > 0 && (busy || !!active || !!pairing);
  $('send').disabled = !active || role !== 'sender' || !verified || pending || transferring || !!peer?.recovering || !selectedFiles.length;
  $('accept').disabled = !active || role !== 'receiver' || !verified || !pending || (peer.batch || peer.pending)?.phase !== 'offered' || choosingDestination || peer.recovering;
  const receiving = active && transferring && (peer.batch || peer.pending).phase !== 'offered';
  $('disk').disabled = !diskSupported || choosingDestination || !!receiving;
  $('persist').disabled = !temporarySupported || !navigator.storage.persist || choosingDestination || !!receiving;
  $('cleanup-temp').disabled = !temporarySupported || choosingDestination;
  $('cancel').disabled = !active && !pairing;
  $('cancel').hidden = $('cancel').disabled;
  $('send-panel').hidden = receiverView || role === 'receiver' || (hasTransfer && (pending || transferring));
  $('pick-files').textContent = ready ? 'Choose more files' : 'Choose files';
  $('share-panel').hidden = receiverView || !(selectedFiles.length || !automatic() || role === 'sender');
  $('share-link-row').hidden = !$('invite').value || ready;
  $('share-title').textContent = ready ? 'Receiver connected' : 'Share this link';
  $('share-note').textContent = ready ? 'Keep this tab open. You can choose more files when this transfer finishes.'
    : $('invite').value ? 'Send this link to your receiver. Keep this tab open.' : busy || pairing || active ? 'Preparing your link…' : 'Create a link to share these files.';
  $('create').hidden = automatic() && (!!active || !!pairing || busy || !selectedFiles.length);
  $('receive-panel').hidden = ready;
  for (const element of document.querySelectorAll('[data-manual-pairing]')) element.hidden = automatic() || ready;
  $('receive-panel').querySelector('summary').textContent = receiverView ? 'You’ve been sent files' : 'Have an invite link?';
  $('incoming-link-field').hidden = receiverView && automatic();
  $('transfer-panel').hidden = !hasTransfer && !received && !batchResults.length && !(!automatic() && role === 'sender' && ready);
  $('send').hidden = automatic() || role !== 'sender';
  $('accept').hidden = role !== 'receiver' || (peer?.batch || peer?.pending)?.phase !== 'offered';
  $('save').hidden = !received?.blob;
  $('discard').hidden = !received?.blob;
  $('discard-batch').hidden = !batchResults.some(entry => entry.blob);
  $('copy-invite').disabled = !$('invite').value || ready;
  const phase = (peer?.pending || peer?.batch)?.phase;
  $('session-state').textContent = !supported ? 'Unavailable' : peer?.closed ? 'Disconnected' : choosingDestination ? 'Choose a destination'
    : phase === 'offered' ? (role === 'receiver' ? 'Review files' : 'Waiting for approval') : ['saving', 'awaiting-receipt'].includes(phase) ? 'Finishing save'
      : transferring ? 'Transferring' : ready ? 'Connected' : pairing || active ? ($('invite').value ? 'Waiting for receiver' : 'Connecting') : 'Ready';
}
function update(event) {
  if (event.kind === 'diagnostics') {
    diagnosticText = JSON.stringify(event.details, null, 2);
    $('connection-info').textContent = diagnosticText;
    $('copy-connection').disabled = false;
  }
  if (event.kind === 'connection') {
    const text = event.recovering ? 'Connection interrupted temporarily. Waiting up to 15 seconds for it to recover; keep both tabs active.'
      : event.restored ? 'Connection restored. The existing session can continue.'
        : `Connection: ${event.state}. ICE: ${event.ice}.`;
    status(text);
    connectionStatus(text);
  }
  if (event.kind === 'ready') {
    ready = true;
    $('check').textContent = event.check;
    if (!$('require-verification').checked) { peer.confirm(); verified = true; }
    else $('advanced').open = true;
    status(verified ? 'Connected. Ready to transfer.' : 'Connected. Compare the check in Advanced to continue.');
    connectionStatus('Connected. Identity comparison is optional unless you required it before connecting.');
    maybeSendSelection();
  } else if (['batch-incoming', 'batch-offered', 'batch-preparing'].includes(event.kind)) {
    pending = true;
    hasTransfer = true;
    $('batch-view').hidden = false;
    $('batch-status').dataset.complete = 'false';
    $('batch-manifest').replaceChildren(...event.items.map(item => {
      const row = document.createElement('li'); row.textContent = `${item.name} — ${format(item.size)}`; return row;
    }));
    $('batch-status').textContent = `${event.items.length} files · ${format(event.size)} · waiting for approval`;
    $('file-info').textContent = `Batch: ${event.items.length} files`;
    $('progress').value = 0;
    status(event.kind === 'batch-preparing' ? 'Sending the file list…' : event.kind === 'batch-incoming' ? 'Review the files, then accept the transfer.' : 'Waiting for the receiver to accept.');
  } else if (event.kind === 'batch-accepted') {
    status(`Batch approved. Waiting for the first of ${event.count} files.`);
  } else if (event.kind === 'incoming' || event.kind === 'offered') {
    pending = true;
    hasTransfer = true;
    stopMeter(); meter = undefined; $('transfer-metrics').hidden = true;
    $('progress').value = 0;
    $('file-info').textContent = `${event.kind === 'incoming' ? 'Incoming' : 'Offered'}: ${event.name}\n${format(event.size)}`;
    if (event.batch) $('batch-status').textContent = `File ${event.batch.index + 1} of ${event.batch.count}: ${event.name}`;
    status(event.batch ? `Preparing file ${event.batch.index + 1} of ${event.batch.count}: ${event.name}` : event.kind === 'incoming' ? 'Review the file, then accept the transfer.' : 'Waiting for the receiver to accept.');
  } else if (event.kind === 'progress') {
    hasTransfer = true; measure(event);
    $('progress').value = event.size ? event.bytes / event.size : 0;
    status(`${event.direction}: ${format(event.bytes)} of ${format(event.size)}.`);
  } else if (event.kind === 'waiting') { stopMeter('Waiting for save'); status('All bytes queued. Waiting for the receiver to finish saving and acknowledge receipt. Keep both tabs open.'); }
  else if (event.kind === 'awaiting-end') { stopMeter('Finalizing…'); status('100% of file bytes received. Waiting for end-of-file confirmation; the destination save is not complete.'); }
  else if (event.kind === 'finalizing') {
    stopMeter('Finalizing save');
    $('progress').value = 1;
    status(event.target === 'disk'
      ? '100% of file bytes received. Finalizing destination save… Keep this tab open. Browser security checks or storage may take time; the save is not complete yet.'
      : '100% of file bytes received. Finalizing the received copy… Keep this tab open.');
  }
  else if (event.kind === 'finalizing-offline' || event.kind === 'draining-offline') {
    connectionStatus('Peer disconnected. Finishing already-received data locally; no further bytes can arrive.');
    status(event.kind === 'finalizing-offline'
      ? 'Peer disconnected after end-of-file confirmation. Finalizing the local save… Keep this tab open until the result is confirmed.'
      : 'Peer disconnected. Checking already-received data and end-of-file confirmation before finalizing. The destination save is not complete yet.');
  }
  else if (event.kind === 'received') {
    stopMeter();
    if (event.batch) addBatchResult(event);
    else { releaseFile(); received = event; }
    pending = !!event.batch && !event.batch.complete;
    $('progress').value = 1;
    $('save').disabled = !!event.batch || event.saved;
    $('discard').disabled = !!event.batch || !event.blob;
    status(event.saved ? 'File received and the destination save completed.' : event.temporary
      ? 'File received into browser temporary storage. Save received file, wait for the download to finish, then discard the temporary copy. Keep this tab open until saved.'
      : 'File received in this browser. Use Save received file to download it.');
    if (event.batch) {
      $('batch-status').dataset.complete = String(event.batch.complete);
      $('batch-status').textContent = `${event.batch.index + 1} of ${event.batch.count} files received${event.batch.complete ? ' · batch complete' : ''}`;
      status(event.batch.complete
        ? `All ${event.batch.count} files received. ${event.saved ? 'Destination saves completed.' : 'Use the individual Save file buttons, wait for downloads to finish, then discard the temporary copies.'}`
        : `File ${event.batch.index + 1} of ${event.batch.count} received. ${event.saved ? 'Destination save completed.' : 'Use its Save file button below.'}`);
    }
    if (!event.acknowledgementSent) {
      clearPairing();
      connectionStatus(event.batch && !event.batch.complete
        ? 'Current file received locally, but acknowledgement could not be sent. Remaining batch files were not received. Create a fresh invite to send the remaining files.'
        : 'Local receipt completed, but acknowledgement could not be sent. The sender may report an interrupted transfer. Create a fresh invite for another file.');
    }
    refreshStorageInfo();
  } else if (event.kind === 'sent') {
    stopMeter();
    pending = !!event.batch && !event.batch.complete;
    $('progress').value = 1;
    status('Receiver acknowledged complete receipt. In direct-to-disk mode, this includes completing the destination save.');
    if (event.batch) {
      $('batch-status').dataset.complete = String(event.batch.complete);
      $('batch-status').textContent = `${event.batch.index + 1} of ${event.batch.count} files acknowledged${event.batch.complete ? ' · batch complete' : ''}`;
      status(event.batch.complete ? `Receiver acknowledged all ${event.batch.count} files. Batch complete.` : `File ${event.batch.index + 1} of ${event.batch.count} acknowledged.`);
    }
    if (!event.batch || event.batch.complete) {
      selectedFiles = []; $('file').value = ''; $('selected-files').replaceChildren();
      $('selection-info').textContent = 'Choose more files to send to this receiver.';
    }
  } else if (event.kind === 'cleanup-warning') {
    status(event.reason, true);
  } else if (event.kind === 'closed') {
    stopMeter('Stopped'); autoOfferWanted = false;
    signalling?.close();
    clearPairing();
    if (!$('batch-view').hidden) $('batch-status').textContent += $('batch-status').dataset.complete === 'true'
      ? ' · connection closed' : ' · batch interrupted; completed results remain available';
    status(event.reason, true);
    connectionStatus(event.reason, true);
    // A fully received file remains saveable until Clear, the next acceptance or page exit.
  }
  controls();
}
function clearPairing() {
  ready = pending = verified = false;
  identityVerified = false;
  $('verified').checked = false;
  $('check').textContent = 'Connection closed';
  $('invite').value = $('answer').value = '';
  $('copy-invite').disabled = $('copy-answer').disabled = true;
}
async function action(work) {
  const current = generation;
  busy = true;
  controls();
  try { await work(current); }
  catch (error) { if (current === generation) {
    peer?.close(error.message); status(error.message, true);
    if (/creation key/i.test(error.message)) { $('advanced').open = true; $('signal-key-section').open = true; }
  } }
  finally { if (current === generation) { busy = false; controls(); } }
}
function newPeer(nextRole, { serverTurn, stunValue } = {}) {
  role = nextRole;
  const current = generation;
  if (typeof stunValue === 'boolean') $('stun').checked = stunValue;
  const useIssued = serverTurn && !($('turn').checked && ($('turn-user').value || $('turn-password').value));
  peer = new TransferPeer(event => { if (current === generation) update(event); }, {
    stun: $('stun').checked,
    turn: useIssued ? { ...serverTurn, relayOnly: $('relay-only').checked }
      : { enabled: $('turn').checked, urls: $('turn-urls').value, username: $('turn-user').value, credential: $('turn-password').value, relayOnly: $('relay-only').checked }
  });
  $('turn-user').value = $('turn-password').value = '';
  peer.reportDiagnostics();
  return peer;
}
function reset() {
  generation++;
  signalling?.close(); signalling = undefined;
  peer?.close();
  peer = undefined;
  releaseFile();
  releaseBatch();
  role = undefined;
  stopMeter(); meter = undefined; $('transfer-metrics').hidden = true;
  selectedFiles = []; receiverView = autoOfferWanted = hasTransfer = identityVerified = false;
  $('selected-files').replaceChildren(); $('selection-info').textContent = 'One file or a batch of up to 1,000.';
  verified = busy = pending = ready = choosingDestination = false;
  for (const id of ['incoming', 'invite', 'reply', 'answer', 'file']) $(id).value = '';
  $('verified').checked = false;
  $('check').textContent = 'Available when connected';
  $('copy-status').textContent = '';
  diagnosticText = '';
  $('connection-info').textContent = 'No connection details yet.';
  $('copy-connection').disabled = true;
  $('connection-copy-status').textContent = '';
  connectionStatus('');
  $('file-info').textContent = 'No file offered.';
  $('progress').value = 0;
  $('batch-view').hidden = true;
  $('batch-manifest').replaceChildren();
  $('batch-status').textContent = '';
  $('turn-user').value = $('turn-password').value = '';
  $('signal-key').value = '';
  $('copy-invite').disabled = $('copy-answer').disabled = true;
  status('Choose files to create a share link.');
  controls();
}
function createInvite() { return action(async current => {
  autoOfferWanted = automatic() && selectedFiles.length > 0;
  if (automatic()) {
    const channel = signalling = new SignallingClient();
    controls(); status('Creating a temporary pairing room…');
    try {
      const key = $('signal-key').value; $('signal-key').value = '';
      const room = await channel.create(key);
      if (current !== generation || channel.closed) return;
      const selectedPeer = newPeer('sender', { serverTurn: room.turn });
      status('Discovering connection candidates…');
      await selectedPeer.invite(room.expires);
      if (current !== generation || channel.closed) return;
      await channel.publish(selectedPeer.offer);
      if (current !== generation || channel.closed) return;
      const link = new URL(location.pathname, location.origin); link.hash = roomFragment(room);
      $('invite').value = link.href; $('copy-invite').disabled = false;
      status('Invite ready. Share it privately. Waiting for the receiver to connect; no reply code is needed.');
      controls();
      const answer = await channel.waitAnswer();
      if (current !== generation || channel.closed) return;
      await selectedPeer.connect(answer);
      channel.finish();
      if (!ready) status('Receiver joined. Connecting browsers…');
    } catch (error) { channel.close(); throw error; }
    return;
  }
  status('Discovering connection candidates…');
  const code = await newPeer('sender').invite();
  if (current !== generation) return;
  const link = new URL(location.pathname, location.origin);
  link.hash = `invite=${code}`;
  $('invite').value = link.href;
  $('copy-invite').disabled = false;
  status('Invite ready. Send it privately, then paste the receiver’s reply code.');
}); }
$('create').onclick = createInvite;
$('join').onclick = () => action(async current => {
  if (automatic()) {
    const invite = parseRoomLink($('incoming').value);
    const channel = signalling = new SignallingClient();
    controls(); status('Claiming this single-use invite…');
    try {
      const room = await channel.join(invite);
      $('incoming').value = '';
      if (current !== generation || channel.closed) return;
      const selectedPeer = newPeer('receiver', { serverTurn: room.turn, stunValue: room.offer.stun });
      status('Exchanging connection details automatically…');
      await selectedPeer.join(room.offer);
      if (current !== generation || channel.closed) return;
      await channel.answer(selectedPeer.answer);
      channel.finish();
      if (!ready) status('Connection details exchanged. Connecting browsers…');
    } catch (error) { channel.close(); throw error; }
    return;
  }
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
  status('Connecting to the receiver…');
});
$('verified').onchange = () => {
  try { peer.confirm(); verified = identityVerified = true; maybeSendSelection(); controls(); }
  catch (error) { status(error.message, true); }
};
function chooseFiles(input) {
  const files = Array.from(input);
  if (!files.length) return;
  if (files.length > MAX_BATCH_FILES || files.some(file => !Number.isSafeInteger(file.size) || file.size > MAX_FILE) || !Number.isSafeInteger(files.reduce((sum, file) => sum + file.size, 0))) {
    status(`Select at most ${MAX_BATCH_FILES} files within this browser’s safe byte-counter range.`, true); return;
  }
  selectedFiles = files;
  $('selected-files').replaceChildren(...files.map(file => { const row = document.createElement('li'); row.textContent = `${file.name} · ${format(file.size).split(' (')[0]}`; return row; }));
  $('selection-info').textContent = `${files.length} ${files.length === 1 ? 'file' : 'files'} · ${format(files.reduce((sum, file) => sum + file.size, 0)).split(' (')[0]}`;
  autoOfferWanted = automatic();
  controls();
  if (automatic()) {
    if (peer && !peer.closed) maybeSendSelection();
    else createInvite();
  }
}
$('file').onchange = () => chooseFiles($('file').files);
$('pick-files').onclick = () => $('file').click();
for (const name of ['dragenter', 'dragover']) $('drop-zone').addEventListener(name, event => { event.preventDefault(); if (!$('file').disabled) $('drop-zone').classList.add('dragging'); });
$('drop-zone').addEventListener('dragleave', () => $('drop-zone').classList.remove('dragging'));
$('drop-zone').addEventListener('drop', event => {
  event.preventDefault(); $('drop-zone').classList.remove('dragging');
  if ($('file').disabled) return;
  if (Array.from(event.dataTransfer?.items || []).some(item => item.webkitGetAsEntry?.()?.isDirectory)) { status('Drop files rather than folders. Select the files inside the folder.', true); return; }
  chooseFiles(event.dataTransfer?.files || []);
});
for (const name of ['dragover', 'drop']) window.addEventListener(name, event => { if (Array.from(event.dataTransfer?.types || []).includes('Files')) event.preventDefault(); });
$('send').onclick = async () => {
  try { await peer.offerFiles(selectedFiles.slice()); }
  catch (error) { if (peer?.batch?.phase === 'preparing') peer.close(error.message); status(error.message, true); }
};
$('accept').onclick = async () => {
  const selectedPeer = peer, selected = peer?.batch || peer?.pending, current = generation;
  let sink;
  try {
    if (!selected || !verified || selected.phase !== 'offered') throw Error('Verify pairing before accepting a file.');
    choosingDestination = true;
    controls();
    if (selected === selectedPeer.batch) {
      let createSink;
      if ($('disk').checked && directSupported && typeof window.showDirectoryPicker === 'function') {
        const parent = await window.showDirectoryPicker({ mode: 'readwrite' });
        if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
        const destination = await directoryBatch(parent);
        createSink = destination.createSink;
        $('storage-status').textContent = `Batch destination: ${destination.name} inside the selected folder. Completed files remain there on interruption.`;
      } else if ($('disk').checked && temporarySupported) {
        if (navigator.storage.estimate) checkQuota(selected.size, await navigator.storage.estimate());
        createSink = item => createTemporarySink(item.size);
      } else {
        if (selected.size > MEMORY_LIMIT) throw Error('The entire batch must fit the 100 MiB memory fallback. Enable disk-backed receiving.');
        createSink = item => new MemorySink(item.size);
      }
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
      await Promise.all([releaseFile(), releaseBatch()]);
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
      selectedPeer.acceptBatch(createSink);
      return;
    }
    if ($('disk').checked && directSupported) {
      // Call the picker directly inside this user gesture, before any await.
      const handle = await window.showSaveFilePicker({ suggestedName: selected.name });
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
      status('Preparing the selected destination…');
      sink = new DiskSink(await handle.createWritable({ keepExistingData: false }));
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) { await sink.abort(); return; }
    } else if ($('disk').checked && temporarySupported) {
      await releaseFile();
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) return;
      status('Checking browser storage and preparing a temporary file…');
      sink = await createTemporarySink(selected.size);
      if (current !== generation || selectedPeer !== peer || selectedPeer.closed) { await sink.abort(); return; }
    } else if (selected.size > MEMORY_LIMIT) throw Error('Files larger than 100 MiB need disk-backed receiving. Enable it or use a browser with supported file storage.');
    await Promise.all([releaseFile(), releaseBatch()]);
    if (current !== generation || selectedPeer !== peer || selectedPeer.closed) { await sink?.abort(); return; }
    selectedPeer.accept(sink);
  } catch (error) {
    await sink?.abort().catch(() => {});
    if (current === generation && selectedPeer === peer && !selectedPeer.closed)
      status(error.name === 'AbortError' ? 'Destination selection cancelled. No transfer started; choose Accept to retry.' : `Cannot receive: ${error.message}`, error.name !== 'AbortError');
  } finally {
    if (current === generation && selectedPeer === peer) { choosingDestination = false; controls(); }
  }
};
$('cancel').onclick = () => {
  autoOfferWanted = false;
  signalling?.close();
  if (peer && !peer.closed) peer.close('Transfer cancelled and connection closed. Incomplete memory data was discarded; pending destination writes will be aborted where possible.');
  else { status('Pairing cancelled. Create a fresh invite to retry.'); controls(); }
};
$('reset').onclick = reset;
for (const [button, field] of [['copy-invite', 'invite'], ['copy-answer', 'answer']]) $(button).onclick = async () => {
  try { await navigator.clipboard.writeText($(field).value); $('copy-status').textContent = 'Copied. Share privately with your intended peer.'; }
  catch { $('copy-status').textContent = 'Clipboard unavailable. Select and copy the text manually.'; $(field).focus(); $(field).select(); }
};
$('save').onclick = () => {
  if (!received?.blob) return;
  if (!objectUrl) objectUrl = URL.createObjectURL(received.blob);
  const link = document.createElement('a');
  link.href = objectUrl;
  link.download = received.name;
  link.click();
};
$('discard').onclick = async () => { await releaseFile(); status('Received copy discarded. Files already saved to your download folder are unchanged.'); await refreshStorageInfo(); };
$('discard-batch').onclick = async () => { await releaseBatch(); status('Received batch copies discarded. Downloads already saved elsewhere are unchanged.'); await refreshStorageInfo(); };
$('cleanup-temp').onclick = () => clearUnusedTemporaryFiles(true);
$('copy-connection').onclick = async () => {
  try { await navigator.clipboard.writeText(diagnosticText); $('connection-copy-status').textContent = 'Connection details copied. IP addresses, credentials and file names are excluded.'; }
  catch { $('connection-copy-status').textContent = 'Clipboard unavailable. Select and copy the displayed details manually.'; }
};
$('persist').onclick = async () => {
  try {
    const allowed = await navigator.storage.persist();
    $('storage-status').textContent = allowed ? 'Persistent browser storage allowed. Quota may increase; Save received file is still required.' : 'Persistent storage was not granted. Transfers can still use the currently available quota.';
  } catch { $('storage-status').textContent = 'Persistent storage could not be requested in this browser context.'; }
  await refreshStorageInfo();
};
$('disk').checked = diskSupported;
$('turn-urls').value = DEFAULT_TURN_URLS;
$('relay-only').onchange = () => { if ($('relay-only').checked) $('turn').checked = true; };
$('turn').onchange = () => { if (!$('turn').checked) $('relay-only').checked = false; };
$('disk').disabled = !diskSupported;
$('disk-help').textContent = directSupported
  ? 'Direct-to-disk is available. Accept opens a destination picker; file data is written incrementally without keeping the whole file in memory. Browser and filesystem capacity still apply.'
  : temporarySupported
    ? 'Large-file receiving uses browser temporary files, subject to quota. After receipt, use Save received file; allow disk space for both copies. Discard, Clear, closing this tab or accepting another file removes the temporary copy where possible. Wait until your download finishes before doing that. Interrupted or abandoned copies are cleared on a later visit.'
    : 'Disk-backed receiving is unavailable here. This browser can receive up to 100 MiB into memory.';
$('temporary-options').hidden = !temporarySupported || directSupported;
if (temporarySupported) clearUnusedTemporaryFiles();
// Fragments are not sent in HTTP requests. Remove from browser history immediately;
// do not create any peer connection or contact STUN merely by opening an invite.
function loadInvite() {
  const fragment = location.hash;
  if (!fragment) return;
  reset();
  history.replaceState(null, '', location.pathname + location.search);
  if (fragment.startsWith('#room=')) {
    receiverView = true; $('receive-panel').open = true;
    $('pair-mode').value = 'automatic'; pairingMode();
    try { parseRoomLink(fragment); $('incoming').value = fragment; status('Invite loaded. Select View files to connect.'); }
    catch (error) { status(error.message, true); }
  } else if (fragment.startsWith('#invite=') && fragment.length <= 100352) {
    receiverView = true; $('receive-panel').open = true;
    $('pair-mode').value = 'manual'; pairingMode();
    $('incoming').value = fragment;
    status('Invite loaded. Review the network option, then create a reply code.');
  } else status('Invalid invite link. Ask for a fresh invite.', true);
}
function pairingMode() {
  for (const element of document.querySelectorAll('[data-manual-pairing]')) element.hidden = automatic();
  $('signal-key-section').hidden = !automatic();
  $('join').textContent = automatic() ? 'View files' : 'Create reply code';
  if (!automatic()) $('receive-panel').open = true;
  $('link-help').textContent = automatic() ? 'Single-use link, valid for ten minutes. Share it privately with the intended receiver.'
    : 'The link contains the complete offer in its fragment. It is long; send it as plain text if your messenger truncates links.';
  $('incoming-help').textContent = automatic() ? 'Open or paste the invite, then connect. This claims the link once and exchanges connection details automatically.'
    : 'Open the sender’s invite, generate a reply code and send it back to the sender.';
}
$('pair-mode').onchange = () => { pairingMode(); controls(); };
pairingMode();
loadInvite();
controls();
window.addEventListener('hashchange', loadInvite);
if (!supported) {
  status('This tool needs HTTPS (or localhost), WebRTC data channels and Web Crypto in a supported browser.', true);
  for (const id of ['create', 'join', 'connect']) $(id).disabled = true;
}
controls();
window.addEventListener('pagehide', () => { reset(); });
