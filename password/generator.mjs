export const DEFAULT_EXCLUDED = "/@&%$";
export const TEMPLATE_MARKER = "<marker>";
export const CLASSES = {
  lower: "abcdefghijklmnopqrstuvwxyz",
  upper: "ABCDEFGHIJKLMNOPQRSTUVWXYZ",
  digits: "0123456789",
  easySymbols: "-+.*_?=",
  symbols: "!\"#$%&'(),/:;<>@[\\]^`{|}~",
};
const ascii = (s) => {
  if (typeof s !== "string" || /[^\x20-\x7e]/.test(s))
    throw Error("Rules support printable ASCII characters only.");
  return [...s];
};
function integer(n, min, max, label) {
  if (!Number.isInteger(n) || n < min || n > max)
    throw Error(`${label} must be ${min}–${max}.`);
  return n;
}
export function compileRules(options = {}) {
  const length = integer(options.length ?? 8, 4, 128, "Length"),
    excluded = new Set(ascii(options.exclude ?? DEFAULT_EXCLUDED));
  const enabled = options.enabled ?? {
    lower: true,
    upper: true,
    digits: true,
    easySymbols: true,
    symbols: true,
  };
  const pool = [
    ...new Set([
      ...Object.entries(CLASSES)
        .filter(([k]) => enabled[k])
        .map(([, s]) => s)
        .join(""),
      ...ascii(options.extra ?? ""),
    ]),
  ].filter((c) => !excluded.has(c));
  if (!pool.length) throw Error("No allowed characters remain.");
  const allowed = new Set(pool),
    fixed = Array(length).fill(null),
    blocks = options.fixed ?? [];
  if (!Array.isArray(blocks) || blocks.length > 10)
    throw Error("Use up to 10 fixed-text rules.");
  for (const block of blocks) {
    const chars = ascii(block.text ?? "");
    if (!chars.length) continue;
    const start =
      block.position === "start"
        ? 0
        : block.position === "end"
          ? length - chars.length
          : integer(block.position, 1, length, "Fixed-text position") - 1;
    if (start < 0 || start + chars.length > length)
      throw Error("Fixed text extends past the password length.");
    chars.forEach((c, i) => {
      if (!allowed.has(c))
        throw Error("Fixed text contains a disabled or excluded character.");
      if (fixed[start + i] !== null && fixed[start + i] !== c)
        throw Error("Fixed-text rules overlap with different characters.");
      fixed[start + i] = c;
    });
  }
  const requirements = new Map();
  for (const c of ascii(options.required ?? "")) {
    if (!allowed.has(c))
      throw Error("Required text contains a disabled or excluded character.");
    requirements.set(c, (requirements.get(c) || 0) + 1);
  }
  const remaining = [];
  for (const [c, count] of requirements) {
    const deficit = Math.max(0, count - fixed.filter((x) => x === c).length);
    for (let i = 0; i < deficit; i++) remaining.push(c);
  }
  const minima = {};
  for (const [key, alphabet] of Object.entries(CLASSES)) {
    const min = integer(
      options.minimum?.[key] ?? (enabled[key] && key !== "easySymbols" ? 1 : 0),
      0,
      length,
      `Minimum ${key}`,
    );
    minima[key] = min;
    const deficit = Math.max(
      0,
      min -
        [...fixed, ...remaining].filter(
          (c) => c !== null && alphabet.includes(c),
        ).length,
    );
    const chars = pool.filter((c) => alphabet.includes(c));
    if (deficit && !chars.length)
      throw Error(`No allowed ${key} characters remain for the minimum.`);
    for (let i = 0; i < deficit; i++) remaining.push(chars);
  }
  if (remaining.length > fixed.filter((c) => c === null).length)
    throw Error(
      "The rules need more free positions. Increase length or reduce requirements.",
    );
  const template = options.template ?? TEMPLATE_MARKER;
  ascii(template);
  if (template.length > 256)
    throw Error("Template must be at most 256 characters.");
  const parts = template.split(TEMPLATE_MARKER);
  if (parts.length !== 2)
    throw Error("Template must contain exactly one <marker>.");
  return {
    length,
    pool,
    fixed,
    remaining,
    minima,
    prefix: parts[0],
    suffix: parts[1],
  };
}
function randomIndex(bound, crypto) {
  const ceiling = Math.floor(0x100000000 / bound) * bound;
  const buffer = new Uint32Array(1);
  do {
    crypto.getRandomValues(buffer);
  } while (buffer[0] >= ceiling);
  return buffer[0] % bound;
}
export function generatePasswords(options = {}, crypto = globalThis.crypto) {
  if (!crypto?.getRandomValues)
    throw Error("Secure browser randomness is unavailable.");
  const rules = compileRules(options),
    count = integer(options.count ?? 1, 1, 20, "Count"),
    passwords = [];
  for (let k = 0; k < count; k++) {
    const picks = rules.remaining.map((c) =>
      Array.isArray(c) ? c[randomIndex(c.length, crypto)] : c,
    );
    const free = rules.fixed.filter((c) => c === null).length;
    while (picks.length < free)
      picks.push(rules.pool[randomIndex(rules.pool.length, crypto)]);
    for (let i = picks.length - 1; i > 0; i--) {
      const j = randomIndex(i + 1, crypto);
      [picks[i], picks[j]] = [picks[j], picks[i]];
    }
    let index = 0;
    passwords.push(
      rules.prefix +
        rules.fixed.map((c) => c ?? picks[index++]).join("") +
        rules.suffix,
    );
  }
  return passwords;
}
