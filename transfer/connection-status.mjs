export const DISCONNECT_GRACE_MS = 15000;
const candidateTypes = ['host', 'srflx', 'prflx', 'relay'];
const known = (value, values) => values.includes(value) ? value : 'unknown';
export const peerState = value => known(value, ['new', 'connecting', 'connected', 'disconnected', 'failed', 'closed']);
export const iceState = value => known(value, ['new', 'checking', 'connected', 'completed', 'disconnected', 'failed', 'closed']);

export function candidateCounts(sdp = '') {
  const counts = { host: 0, srflx: 0, prflx: 0, relay: 0 };
  if (typeof sdp !== 'string') return counts;
  for (const line of sdp.split(/\r?\n/)) {
    if (!line.startsWith('a=candidate:')) continue;
    const type = line.match(/\btyp (host|srflx|prflx|relay)\b/)?.[1];
    if (type) counts[type]++;
  }
  return counts;
}
export function selectedRoute(stats) {
  if (typeof stats?.values !== 'function' || typeof stats?.get !== 'function') return null;
  const records = [...stats.values()];
  const transport = records.find(record => record.type === 'transport' && record.selectedCandidatePairId);
  const pair = transport ? stats.get(transport.selectedCandidatePairId) : records.find(record => record.type === 'candidate-pair' && record.state === 'succeeded' && record.nominated);
  if (!pair) return null;
  const local = stats.get(pair.localCandidateId), remote = stats.get(pair.remoteCandidateId);
  return {
    evidence: transport ? 'selected transport' : 'nominated pair',
    localType: known(local?.candidateType, candidateTypes),
    remoteType: known(remote?.candidateType, candidateTypes),
    protocol: known(local?.protocol, ['udp', 'tcp'])
  };
}
export function networkFailure(cause, opened, turnConfigured = false) {
  const detail = cause === 'disconnected-timeout'
    ? 'The connection stayed disconnected for 15 seconds.'
    : cause === 'establishment-timeout' ? 'A connection was not established within 60 seconds.'
      : 'The browser reported an ICE/peer connection failure.';
  return `${opened ? 'The established connection was lost.' : 'Pairing failed before the file channel opened.'} ${detail} Keep both tabs active and try a fresh invite. ${turnConfigured
    ? 'TURN is configured in this browser. Check the relay service, credential validity and allowed TURN/relay ports. Configuration alone does not prove a relay was available; review candidate types and discovery error codes.'
    : 'Trying the same Wi-Fi can help isolate a network restriction. Some mobile, VPN or corporate networks require a TURN relay; no relay is configured here.'}`;
}
