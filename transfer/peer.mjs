import { MAX_FILE, CHUNK, READ_BLOCK, WINDOW, ACK_INTERVAL, FINAL_SAVE_TIMEOUT_MS, RECEIPT_WAIT_MS, VERSION, INVITE_MS, STUN, randomId, validateSignal, encodeSignal, pairingCheck, parseControl } from './protocol.mjs?v=5';
import { MemorySink } from './receive-sink.mjs?v=5';
import { DISCONNECT_GRACE_MS, candidateCounts, selectedRoute, peerState, iceState, networkFailure } from './connection-status.mjs?v=5';

// One peer, one reliable ordered data channel, one file at a time. No automatic downloads.
export class TransferPeer {
  constructor(onUpdate, { stun = true } = {}) {
    this.update = onUpdate;
    this.stun = stun;
    this.closed = false;
    this.abort = new AbortController();
    this.verified = false;
    this.pending = null;
    this.transportEnded = false;
    this.localSaveStatus = 'not-started';
    this.localSaveError = null;
    this.recovering = false;
    this.channelOpened = false;
    this.resumptionWaiters = new Set();
    this.stateHistory = [];
    this.iceErrorCodes = [];
    this.startedUtc = new Date().toISOString();
    this.pc = new RTCPeerConnection({ iceServers: stun ? [{ urls: STUN }] : [], iceCandidatePoolSize: 0 });
    this.pc.onconnectionstatechange = () => this.connectionChanged();
    this.pc.oniceconnectionstatechange = () => this.connectionChanged();
    this.pc.onicecandidateerror = event => {
      if (this.closed) return;
      if (Number.isInteger(event.errorCode) && event.errorCode >= 0 && event.errorCode <= 999 && !this.iceErrorCodes.includes(event.errorCode))
        this.iceErrorCodes = [...this.iceErrorCodes, event.errorCode].slice(-8);
      this.reportDiagnostics();
    };
    this.deadline = setTimeout(() => this.close('Pairing timed out. Create a fresh invite.'), INVITE_MS);
    this.messages = Promise.resolve();
  }
  active() { if (this.closed) throw Error('This connection has been closed. Create a new invite.'); }
  connectionChanged() {
    if (this.closed || this.transportEnded) return;
    const state = peerState(this.pc.connectionState), ice = iceState(this.pc.iceConnectionState);
    const key = `${state}/${ice}`;
    if (key !== this.lastStateKey) {
      this.lastStateKey = key;
      this.stateHistory.push({ utc: new Date().toISOString(), peer: state, ice });
      this.stateHistory = this.stateHistory.slice(-16);
    }
    if (state === 'failed' || ice === 'failed') return this.failNetwork('browser-failed');
    if (state === 'closed' || ice === 'closed') return this.connectionLost('The browser closed the peer connection. Create a fresh invite to retry.');
    if (state === 'disconnected' || ice === 'disconnected') {
      if (!this.recovering) {
        this.recovering = true;
        this.disconnectTimer = setTimeout(() => { if (!this.closed && this.recovering) this.failNetwork('disconnected-timeout'); }, DISCONNECT_GRACE_MS);
      }
      this.update({ kind: 'connection', state, ice, recovering: true });
    } else {
      const restored = this.recovering && state === 'connected' && ['connected', 'completed'].includes(ice);
      if (restored) {
        this.recovering = false;
        clearTimeout(this.disconnectTimer);
        for (const resume of [...this.resumptionWaiters]) resume();
      }
      this.update({ kind: 'connection', state, ice, recovering: this.recovering, restored });
    }
    this.reportDiagnostics();
  }
  failNetwork(cause) {
    this.networkCause = cause;
    this.connectionLost(networkFailure(cause, this.channelOpened));
  }
  connectionLost(reason) {
    if (this.closed || this.transportEnded) return;
    if (this.role !== 'receiver' || !['receiving', 'saving'].includes(this.pending?.phase)) return this.close(reason);
    this.transportEnded = true;
    this.recovering = false;
    this.lastStateBeforeClose = { peer: peerState(this.pc.connectionState), ice: iceState(this.pc.iceConnectionState) };
    this.captureCandidateTypes();
    clearTimeout(this.disconnectTimer);
    clearTimeout(this.deadline);
    clearTimeout(this.idle);
    this.channel?.close();
    this.pc.close();
    this.update({ kind: this.pending.phase === 'saving' ? 'finalizing-offline' : 'draining-offline' });
    this.reportDiagnostics();
    // Native close can arrive while already-received data/done messages await
    // disk I/O. Drain that bounded queue before deciding whether EOF is missing.
    (async () => {
      let tail;
      do { tail = this.messages; await tail; } while (!this.closed && tail !== this.messages);
      if (!this.closed && this.pending?.phase === 'receiving')
        this.close('Connection ended before the complete file and its end-of-file confirmation were processed. The destination save was not completed; do not use a .crswap staging file.');
    })().catch(error => this.close(error.message));
  }
  waitForConnection() {
    this.active();
    if (!this.recovering) return Promise.resolve();
    return new Promise((resolve, reject) => {
      const finish = error => {
        this.resumptionWaiters.delete(finish);
        this.abort.signal.removeEventListener('abort', cancelled);
        if (error) reject(error); else resolve();
      };
      const cancelled = () => finish(Error('Transfer cancelled while waiting for the connection.'));
      this.resumptionWaiters.add(finish);
      this.abort.signal.addEventListener('abort', cancelled, { once: true });
    });
  }
  diagnostics() {
    if (!this.closed) this.captureCandidateTypes();
    return {
      startedUtc: this.startedUtc, closed: this.closed, peerState: peerState(this.pc.connectionState),
      iceState: iceState(this.pc.iceConnectionState),
      fileChannelEverOpened: this.channelOpened, recovering: this.recovering,
      transportEndedDuringReceive: this.transportEnded,
      localSaveStatus: this.localSaveStatus, localSaveError: this.localSaveError,
      endCause: this.networkCause || null, lastStateBeforeClose: this.lastStateBeforeClose || null,
      stunEnabled: this.stun, turnConfigured: false,
      localCandidateTypes: this.localCandidateTypes || null,
      remoteCandidateTypes: this.remoteCandidateTypes || null,
      lastObservedRoute: this.lastRoute || null, iceErrorCodes: this.iceErrorCodes,
      stateHistory: this.stateHistory,
      privacy: 'No IP addresses, ports, raw session descriptions, credentials, file names or file contents included.'
    };
  }
  captureCandidateTypes() {
    // Firefox throws when reading session descriptions after close. Retain only
    // type counts observed while accessible; never cache SDP in diagnostics.
    for (const side of ['local', 'remote']) {
      try { this[`${side}CandidateTypes`] = candidateCounts(this.pc[`${side}Description`]?.sdp); }
      catch { /* Preserve earlier counts; unavailable metadata is not fatal. */ }
    }
  }
  async reportDiagnostics() {
    const revision = this.diagnosticRevision = (this.diagnosticRevision || 0) + 1;
    this.update({ kind: 'diagnostics', details: this.diagnostics() });
    if (this.closed || this.transportEnded || !this.pc.getStats) return;
    try {
      const stats = await this.pc.getStats();
      if (revision !== this.diagnosticRevision || this.closed) return;
      this.lastRoute = selectedRoute(stats);
      this.update({ kind: 'diagnostics', details: this.diagnostics() });
    } catch { /* Missing statistics remain unknown; never fail a transfer for metadata. */ }
  }
  watchChannel(channel) {
    if (this.channel || channel.label !== `d0xd-file-v${VERSION}` || !channel.ordered || channel.maxRetransmits !== null || channel.maxPacketLifeTime !== null)
      return this.close('Unexpected or unreliable data channel.');
    this.channel = channel;
    channel.binaryType = 'arraybuffer';
    channel.bufferedAmountLowThreshold = 64 * 1024;
    channel.onopen = async () => {
      try {
        this.active();
        this.channelOpened = true;
        if (!this.offer || !this.answer) throw Error('Missing pairing descriptions.');
        const check = await pairingCheck(this.offer, this.answer);
        this.active();
        clearTimeout(this.deadline);
        this.update({ kind: 'ready', check });
        this.touch();
        this.reportDiagnostics();
      } catch (error) { this.close(error.message); }
    };
    channel.onmessage = event => {
      // Bound the JS queue even if a remote implementation ignores our credits.
      const length = typeof event.data === 'string' ? event.data.length * 2 : event.data.byteLength;
      this.queuedBytes = (this.queuedBytes || 0) + length;
      if (!Number.isSafeInteger(this.queuedBytes) || this.queuedBytes > WINDOW + CHUNK + 4096) return this.close('Peer exceeded the receive window. Transfer aborted.');
      this.messages = this.messages.then(() => this.receive(event.data)).catch(error => this.close(error.message)).finally(() => { this.queuedBytes -= length; });
    };
    channel.onerror = () => this.connectionLost('Data channel error. Transfer stopped.');
    channel.onclose = () => this.connectionLost('Peer disconnected. Transfer stopped.');
  }
  touch() {
    clearTimeout(this.idle);
    if (this.transportEnded) return;
    const saving = ['saving', 'awaiting-receipt'].includes(this.pending?.phase);
    this.idle = setTimeout(() => this.close(saving ? 'Final save confirmation did not arrive within eleven minutes. Check the receiver’s save status.' : 'No transfer activity for five minutes. Connection closed.'), saving ? RECEIPT_WAIT_MS : 5 * 60 * 1000);
  }
  async gather(description) {
    await this.pc.setLocalDescription(description);
    this.active();
    await new Promise((resolve, reject) => {
      let timer;
      const finish = error => {
        clearTimeout(timer);
        this.pc.removeEventListener('icegatheringstatechange', changed);
        this.pc.removeEventListener('connectionstatechange', changed);
        this.abort.signal.removeEventListener('abort', cancelled);
        if (error) reject(error); else resolve();
      };
      const changed = () => {
        if (this.closed) finish(Error('Pairing cancelled.'));
        else if (this.pc.iceGatheringState === 'complete') finish();
      };
      const cancelled = () => finish(Error('Pairing cancelled.'));
      this.pc.addEventListener('icegatheringstatechange', changed);
      this.pc.addEventListener('connectionstatechange', changed);
      this.abort.signal.addEventListener('abort', cancelled, { once: true });
      timer = setTimeout(() => finish(Error('Network candidate discovery timed out. Retry or disable public STUN.')), 15000);
      changed();
    });
    this.active();
    const sdp = this.pc.localDescription.sdp;
    if (!/^a=candidate:/m.test(sdp)) throw Error('No network candidates are available. Browser policy, VPN or network restrictions may block direct WebRTC. No relay is configured.');
    return sdp;
  }
  async invite() {
    this.role = 'sender';
    this.watchChannel(this.pc.createDataChannel(`d0xd-file-v${VERSION}`, { ordered: true }));
    const expires = Date.now() + INVITE_MS;
    const sdp = await this.gather(await this.pc.createOffer());
    this.offer = validateSignal({ v: VERSION, id: randomId(), expires, type: 'offer', sdp, stun: this.stun });
    return encodeSignal(this.offer);
  }
  async join(signal) {
    this.offer = validateSignal(signal);
    if (this.offer.type !== 'offer' || this.offer.stun !== this.stun) throw Error('Expected an invite with matching public STUN preference.');
    this.role = 'receiver';
    clearTimeout(this.deadline);
    this.deadline = setTimeout(() => this.close('Invite expired before pairing finished. Create a fresh invite.'), this.offer.expires - Date.now());
    this.pc.ondatachannel = event => this.watchChannel(event.channel);
    await this.pc.setRemoteDescription({ type: 'offer', sdp: this.offer.sdp });
    this.active();
    const sdp = await this.gather(await this.pc.createAnswer());
    this.answer = validateSignal({ ...this.offer, type: 'answer', sdp });
    return encodeSignal(this.answer);
  }
  async connect(signal) {
    this.active();
    const answer = validateSignal(signal);
    if (this.role !== 'sender' || !this.offer || this.answer || answer.type !== 'answer' || answer.id !== this.offer.id ||
        answer.expires !== this.offer.expires || answer.stun !== this.offer.stun) throw Error('This reply does not match the current invite.');
    this.answer = answer;
    await this.pc.setRemoteDescription({ type: 'answer', sdp: answer.sdp });
    this.active();
    // ICE failure normally reports quickly; bound black-holed paths as well.
    clearTimeout(this.deadline);
    this.deadline = setTimeout(() => this.failNetwork('establishment-timeout'), 60000);
  }
  confirm() {
    this.active();
    if (this.recovering) throw Error('Wait for the connection to recover before verifying pairing.');
    if (!this.channel || this.channel.readyState !== 'open') throw Error('Connect before verifying the pairing check.');
    this.verified = true;
    this.touch();
  }
  control(value) {
    this.active();
    if (this.channel?.readyState !== 'open') throw Error('The peer is not connected.');
    this.channel.send(JSON.stringify(value));
    this.touch();
  }
  offerFile(file) {
    this.active();
    if (this.recovering) throw Error('Wait for the connection to recover before offering a file.');
    if (this.role !== 'sender' || !this.verified || this.pending) throw Error('Verify pairing and finish the current transfer first.');
    if (!file || !Number.isSafeInteger(file.size) || file.size < 0 || file.size > MAX_FILE || file.name.length > 255)
      throw Error('Choose one file with a valid browser-reported size.');
    const meta = parseControl(JSON.stringify({ kind: 'file', id: randomId(), name: file.name, size: file.size }));
    this.localSaveStatus = 'not-started';
    this.localSaveError = null;
    this.pending = { ...meta, file, phase: 'offered', bytes: 0, acked: 0 };
    this.control(meta);
    this.update({ ...meta, kind: 'offered' });
  }
  accept(sink) {
    this.active();
    if (this.recovering) throw Error('Wait for the connection to recover before accepting a file.');
    const pending = this.pending;
    if (this.role !== 'receiver' || !this.verified || pending?.phase !== 'offered') throw Error('Verify pairing before accepting a file.');
    pending.sink = sink || new MemorySink(pending.size);
    pending.phase = 'receiving';
    pending.lastAck = 0;
    this.control({ kind: 'accept', id: pending.id });
    this.update({ kind: 'progress', bytes: 0, size: pending.size, direction: 'Receiving' });
  }
  async credit(pending, nextBytes) {
    while (pending.bytes + nextBytes - pending.acked > WINDOW) {
      this.active();
      await new Promise((resolve, reject) => {
        const finish = error => {
          clearTimeout(timer);
          this.abort.signal.removeEventListener('abort', cancelled);
          pending.wake = undefined;
          if (error) reject(error); else resolve();
        };
        const cancelled = () => finish(Error('Transfer cancelled.'));
        const timer = setTimeout(() => finish(Error('Receiver has not acknowledged data for 30 seconds.')), 30000);
        pending.wake = () => finish();
        this.abort.signal.addEventListener('abort', cancelled, { once: true });
      });
    }
    this.active();
  }
  async io(work, finalSave = false) {
    let timer;
    const timeout = finalSave ? FINAL_SAVE_TIMEOUT_MS : 30000;
    try { return await Promise.race([work, new Promise((_, reject) => {
      timer = setTimeout(() => reject(Object.assign(Error(finalSave
        ? 'All file bytes arrived, but the browser did not confirm the final save within ten minutes. The destination is not confirmed complete; do not rename a .crswap staging file.'
        : 'Destination write stalled for 30 seconds.'), { name: finalSave ? 'FinalSaveTimeoutError' : 'WriteTimeoutError' })), timeout);
    })]); }
    finally { clearTimeout(timer); }
  }
  async drain() {
    this.active();
    if (this.channel.readyState !== 'open') throw Error('Connection closed while sending.');
    if (this.channel.bufferedAmount <= 256 * 1024) return;
    await new Promise((resolve, reject) => {
      const channel = this.channel;
      const finish = error => {
        clearTimeout(timer);
        channel.removeEventListener('bufferedamountlow', low);
        channel.removeEventListener('close', closed);
        if (error) reject(error); else resolve();
      };
      const low = () => finish();
      const closed = () => finish(Error('Connection closed while sending.'));
      const timer = setTimeout(() => finish(Error('Sending stalled for 30 seconds.')), 30000);
      channel.addEventListener('bufferedamountlow', low);
      channel.addEventListener('close', closed);
      if (channel.bufferedAmount <= 64 * 1024) finish();
    });
    this.active();
  }
  async sendFile(pending) {
    pending.phase = 'sending';
    for (let offset = 0; offset < pending.size; offset += READ_BLOCK) {
      await this.waitForConnection();
      await this.credit(pending, Math.min(CHUNK, pending.size - offset));
      const block = await pending.file.slice(offset, offset + READ_BLOCK).arrayBuffer();
      this.active();
      if (this.pending !== pending || block.byteLength !== Math.min(READ_BLOCK, pending.size - offset)) throw Error('Source file changed or transfer was cancelled.');
      for (let index = 0; index < block.byteLength; index += CHUNK) {
        const bytes = new Uint8Array(block, index, Math.min(CHUNK, block.byteLength - index));
        await this.credit(pending, bytes.byteLength);
        await this.drain();
        await this.waitForConnection();
        this.active();
        this.channel.send(bytes);
        pending.bytes += bytes.byteLength;
        this.touch();
        this.progress(pending, 'Sending');
      }
    }
    pending.phase = 'awaiting-receipt';
    this.control({ kind: 'done', id: pending.id });
    this.update({ kind: 'waiting' });
  }
  progress(pending, direction) {
    const now = performance.now();
    if (!pending.updated || now - pending.updated > 120 || pending.bytes === pending.size) {
      pending.updated = now;
      this.update({ kind: 'progress', bytes: pending.bytes, size: pending.size, direction });
    }
  }
  async receive(data) {
    this.active();
    this.touch();
    if (typeof data !== 'string') {
      const pending = this.pending;
      if (this.role !== 'receiver' || !this.verified || pending?.phase !== 'receiving' || !(data instanceof ArrayBuffer) ||
          !data.byteLength || data.byteLength > CHUNK || pending.bytes + data.byteLength > pending.size)
        throw Error('Unexpected or oversized file data. Transfer discarded.');
      await this.io(pending.sink.write(data));
      if (pending.bytes + data.byteLength === pending.size && pending.sink.flush) await this.io(pending.sink.flush());
      this.active();
      pending.bytes += data.byteLength;
      if (pending.bytes - pending.lastAck >= ACK_INTERVAL || pending.bytes === pending.size) {
        if (!this.transportEnded) {
          try { this.control({ kind: 'ack', id: pending.id, bytes: pending.bytes }); }
          catch { this.connectionLost('The progress acknowledgement could not reach the sender.'); }
        }
        pending.lastAck = pending.bytes;
      }
      this.progress(pending, 'Receiving');
      if (pending.bytes === pending.size) this.update({ kind: 'awaiting-end' });
      return;
    }
    const message = parseControl(data);
    if (message.kind === 'file') {
      if (this.role !== 'receiver' || this.pending) throw Error('Unexpected file offer.');
      this.pending = { ...message, phase: 'offered', bytes: 0 };
      this.localSaveStatus = 'not-started';
      this.localSaveError = null;
      this.update({ ...message, kind: 'incoming' });
      return;
    }
    const pending = this.pending;
    if (!pending || message.id !== pending.id) throw Error('Transfer identity does not match.');
    if (message.kind === 'ack' && this.role === 'sender' && ['sending', 'awaiting-receipt'].includes(pending.phase)) {
      if (message.bytes <= pending.acked || message.bytes > pending.bytes) throw Error('Invalid or repeated byte acknowledgement.');
      pending.acked = message.bytes;
      pending.wake?.();
    } else if (message.kind === 'accept' && this.role === 'sender' && pending.phase === 'offered') {
      // Do not block the incoming-message chain during asynchronous file reading.
      this.sendFile(pending).catch(error => this.close(error.message));
    } else if (message.kind === 'done' && this.role === 'receiver' && pending.phase === 'receiving' && pending.bytes === pending.size) {
      pending.phase = 'saving';
      this.localSaveStatus = 'finalizing';
      this.touch();
      this.update({ kind: 'finalizing', target: pending.sink.kind || 'unknown' });
      this.reportDiagnostics();
      let result;
      try { result = await this.io(pending.sink.finish(), true); }
      catch (error) {
        if (!this.closed) {
          this.localSaveStatus = 'failed';
          this.localSaveError = ['AbortError', 'SecurityError', 'NotAllowedError', 'QuotaExceededError', 'NotFoundError', 'NoModificationAllowedError', 'InvalidStateError', 'FinalSaveTimeoutError'].includes(error.name) ? error.name : 'SaveError';
        }
        throw Error(`The browser did not complete the final save (${this.localSaveError || 'cancelled'}). ${error.message} A .crswap file is not a confirmed completed download.`);
      }
      this.active();
      this.localSaveStatus = 'completed';
      let acknowledgementSent = false;
      if (!this.transportEnded) {
        try { this.control({ kind: 'received', id: pending.id }); acknowledgementSent = true; }
        catch { this.connectionLost('The file was saved locally, but its acknowledgement could not reach the sender.'); }
      }
      this.pending = null;
      if (this.transportEnded) { this.closed = true; this.abort?.abort(); }
      this.update({ kind: 'received', name: pending.name, size: pending.size, ...result, acknowledgementSent });
      this.reportDiagnostics();
    } else if (message.kind === 'received' && this.role === 'sender' && pending.phase === 'awaiting-receipt') {
      this.pending = null;
      this.update({ kind: 'sent', name: pending.name, size: pending.size });
    } else throw Error('Unexpected transfer state or incomplete file.');
  }
  close(reason = 'Connection closed.') {
    if (this.closed) return;
    if (!this.transportEnded) this.lastStateBeforeClose = { peer: peerState(this.pc.connectionState), ice: iceState(this.pc.iceConnectionState) };
    this.captureCandidateTypes();
    this.closed = true;
    this.recovering = false;
    this.diagnosticRevision = (this.diagnosticRevision || 0) + 1;
    clearTimeout(this.disconnectTimer);
    this.abort?.abort();
    clearTimeout(this.deadline);
    clearTimeout(this.idle);
    if (this.pending?.phase === 'saving') {
      if (this.localSaveStatus === 'finalizing') this.localSaveStatus = 'cancelled';
      reason += ' A final save was already in progress; check the intended destination because a complete file may remain. Do not treat a .crswap staging file as a completed save.';
    }
    const sink = this.pending?.sink;
    this.pending = null;
    sink?.abort().catch(() => this.update({ kind: 'cleanup-warning', reason: 'The browser could not confirm destination cleanup. Check the selected file before using it.' }));
    this.channel?.close();
    this.pc.close();
    this.update({ kind: 'closed', reason });
    if (this.startedUtc) this.update({ kind: 'diagnostics', details: this.diagnostics() });
  }
}
