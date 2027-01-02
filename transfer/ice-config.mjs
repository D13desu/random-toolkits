import { STUN } from './protocol.mjs?v=7';

export const DEFAULT_TURN_URLS = 'turn:turn.d0xd.com:3478?transport=udp\nturn:turn.d0xd.com:3478?transport=tcp';

// TURN authentication belongs to this browser session, never to the invite,
// diagnostics, storage or a static public configuration file.
export function iceConfiguration(stun = true, turn = {}) {
  const iceServers = stun ? [{ urls: STUN }] : [];
  if (!turn.enabled) {
    if (turn.relayOnly) throw Error('Enable TURN before selecting relay-only mode.');
    return { iceServers, iceTransportPolicy: 'all', iceCandidatePoolSize: 0 };
  }
  const urls = typeof turn.urls === 'string' ? turn.urls.trim().split(/\s+/) : [];
  if (!urls.length || urls.length > 4 || urls.some(url => {
    const match = url.match(/^(turns?):(\[[0-9a-f:.]+\]|[a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?)(?::([0-9]{1,5}))?(?:\?transport=(udp|tcp))?$/i);
    return !match || (match[3] && (+match[3] < 1 || +match[3] > 65535)) || (match[1].toLowerCase() === 'turns' && match[4]?.toLowerCase() === 'udp');
  })) throw Error('Enter up to four TURN URLs, such as turn:turn.d0xd.com:3478?transport=udp or turns:your-host:5349?transport=tcp.');
  if (typeof turn.username !== 'string' || typeof turn.credential !== 'string' || !turn.username.trim() || !turn.credential || turn.username.length > 1024 || turn.credential.length > 1024)
    throw Error('Enter this session’s TURN username and password. Use issued credentials, never the coturn shared authentication secret.');
  iceServers.push({ urls, username: turn.username, credential: turn.credential, credentialType: 'password' });
  return { iceServers, iceTransportPolicy: turn.relayOnly ? 'relay' : 'all', iceCandidatePoolSize: 0 };
}
