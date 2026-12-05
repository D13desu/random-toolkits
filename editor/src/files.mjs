// Local file codecs and recovery validation. No filesystem/network/browser storage access.
export const MAX_FILE_BYTES = 100 * 1024 * 1024;
export const MAX_OPEN_BYTES = 256 * 1024 * 1024;
export const MAX_DRAFT_BYTES = 2 * 1024 * 1024;
export const LANGUAGES = ['auto', 'text', 'powershell', 'shell', 'json', 'yaml', 'javascript', 'typescript', 'html', 'css', 'python', 'sql', 'xml', 'markdown'];
export const ENCODINGS = ['utf-8', 'utf-8-bom', 'utf-16le', 'utf-16be'];
export const LINE_ENDINGS = ['LF', 'CRLF', 'CR'];
export function detectLanguage(name) {
  const extension = name.toLowerCase().split('.').pop();
  return ({ ps1: 'powershell', psm1: 'powershell', psd1: 'powershell', sh: 'shell', bash: 'shell', zsh: 'shell', json: 'json', yaml: 'yaml', yml: 'yaml', js: 'javascript', mjs: 'javascript', cjs: 'javascript', jsx: 'javascript', ts: 'typescript', tsx: 'typescript', html: 'html', htm: 'html', css: 'css', py: 'python', sql: 'sql', xml: 'xml', svg: 'xml', md: 'markdown', markdown: 'markdown' })[extension] || 'text';
}
export function decodeFile(bytes) {
  if (bytes.byteLength > MAX_FILE_BYTES) throw new Error('Open text files up to 100 MiB.');
  let encoding = 'utf-8', label = 'utf-8', offset = 0;
  if (bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) { encoding = 'utf-8-bom'; offset = 3; }
  else if (bytes[0] === 0xff && bytes[1] === 0xfe) { encoding = label = 'utf-16le'; offset = 2; }
  else if (bytes[0] === 0xfe && bytes[1] === 0xff) { encoding = label = 'utf-16be'; offset = 2; }
  let original;
  try { original = new TextDecoder(label, { fatal: true, ignoreBOM: true }).decode(bytes.subarray(offset)); }
  catch { throw new Error('Unsupported or invalid text encoding. Use UTF-8 or UTF-16 with a byte-order mark.'); }
  if (original.includes('\0')) throw new Error('This appears to be a binary file. Open a text file instead.');
  // Track only the first ending and the three possible kinds, rather than
  // allocating an array entry for every line of a large file.
  let first = '', kinds = 0;
  const endings = /\r\n|\r|\n/g;
  for (let match; (match = endings.exec(original));) {
    first ||= match[0];
    kinds |= match[0] === '\r\n' ? 1 : match[0] === '\r' ? 2 : 4;
  }
  return {
    text: original.replace(/\r\n?|\n/g, '\n'), encoding,
    eol: first === '\r\n' ? 'CRLF' : first === '\r' ? 'CR' : 'LF',
    mixed: Boolean(kinds & (kinds - 1))
  };
}
export function encodeFile(text, encoding, eol) {
  if (!ENCODINGS.includes(encoding) || !LINE_ENDINGS.includes(eol)) throw new Error('Unsupported file format.');
  const output = text.replace(/\r\n?|\n/g, { LF: '\n', CRLF: '\r\n', CR: '\r' }[eol]);
  if (encoding === 'utf-8') return new TextEncoder().encode(output);
  if (encoding === 'utf-8-bom') {
    const content = new TextEncoder().encode(output), bytes = new Uint8Array(content.length + 3);
    bytes.set([0xef, 0xbb, 0xbf]); bytes.set(content, 3); return bytes;
  }
  const bytes = new Uint8Array(output.length * 2 + 2), little = encoding === 'utf-16le';
  bytes.set(little ? [0xff, 0xfe] : [0xfe, 0xff]);
  const view = new DataView(bytes.buffer);
  for (let i = 0; i < output.length; i++) view.setUint16(2 + i * 2, output.charCodeAt(i), little);
  return bytes;
}
export function safeName(name) {
  const value = String(name).replace(/[\x00-\x1f\x7f/\\]/g, '_').trim().slice(0, 180);
  return value && value !== '.' && value !== '..' ? value : 'Untitled.txt';
}
export function validateDrafts(json) {
  if (new TextEncoder().encode(json).length > MAX_DRAFT_BYTES) throw new Error('Draft recovery exceeds 2 MiB.');
  const data = JSON.parse(json);
  if (data.version !== 1 || !Array.isArray(data.tabs) || data.tabs.length > 30 || data.tabs.length === 0) throw new Error('Invalid recovery data.');
  return data.tabs.map(tab => {
    if (typeof tab.text !== 'string' || typeof tab.name !== 'string' || !ENCODINGS.includes(tab.encoding) || !LINE_ENDINGS.includes(tab.eol) || !LANGUAGES.includes(tab.language)) throw new Error('Invalid recovery tab.');
    return { name: safeName(tab.name), text: tab.text.replace(/\r\n?/g, '\n'), encoding: tab.encoding, eol: tab.eol, language: tab.language };
  });
}
