const printable = (n) =>
  n === 9 || (n >= 32 && n <= 126) || (n >= 160 && n <= 255);
const hex = (n) => "0x" + n.toString(16).toUpperCase();
const crcTable = Uint32Array.from({ length: 256 }, (_, i) => {
  let c = i;
  for (let j = 0; j < 8; j++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
export function analyseBinary(buffer, minLength = 4) {
  if (!Number.isInteger(minLength) || minLength < 4 || minLength > 256)
    throw Error("Minimum string length must be 4–256.");
  const b = new Uint8Array(buffer),
    v = new DataView(buffer),
    strings = [],
    warnings = [],
    hits = [];
  if (b.length > 100 * 1024 * 1024)
    throw Error("Binary input exceeds 100 MiB.");
  let characters = 0,
    limited = false;
  function run(start, end, step, encoding) {
    const count = (end - start) / step;
    if (count < minLength) return;
    if (strings.length >= 50000 || characters >= 4 * 1024 * 1024) {
      limited = true;
      return;
    }
    const cap = Math.min(count, 4096, 4 * 1024 * 1024 - characters);
    let value = "";
    for (let i = 0; i < cap; i++)
      value += String.fromCharCode(
        step === 1
          ? b[start + i]
          : encoding === "UTF-16LE"
            ? b[start + i * 2] | (b[start + i * 2 + 1] << 8)
            : (b[start + i * 2] << 8) | b[start + i * 2 + 1],
      );
    characters += cap;
    strings.push({
      offset: start,
      offsetHex: hex(start),
      byteLength: end - start,
      encoding,
      text: value,
      truncated: cap < count,
      characters: count,
      category: /https?:\/\/|ftp:\/\//i.test(value)
        ? "URL"
        : /(?:[A-Za-z]:\\|\\\\|\/(?:etc|usr|home|var)\/)/.test(value)
          ? "Path"
          : "Text",
    });
  }
  // ASCII pass; wide passes cover both alignments, independent of file offset.
  for (let p = 0, start = 0; p <= b.length; p++) {
    if (p < b.length && (b[p] === 9 || (b[p] >= 32 && b[p] <= 126))) continue;
    run(start, p, 1, "ASCII");
    start = p + 1;
    if (limited) break;
  }
  for (const encoding of ["UTF-16LE", "UTF-16BE"])
    for (const alignment of [0, 1]) {
      if (limited) break;
      let start = alignment,
        p = alignment;
      for (; p + 1 < b.length; p += 2) {
        const n =
          encoding === "UTF-16LE"
            ? b[p] | (b[p + 1] << 8)
            : (b[p] << 8) | b[p + 1];
        if (printable(n)) continue;
        run(start, p, 2, encoding);
        start = p + 2;
        if (limited) break;
      }
      if (!limited) run(start, p, 2, encoding);
    }
  strings.sort((a, c) => a.offset - c.offset || c.byteLength - a.byteLength);
  // Opposite-endian passes can see a shorter shifted alias of the same run.
  const unique = [];
  let wideEnd = -1;
  for (const s of strings) {
    if (s.encoding !== "ASCII") {
      if (s.offset + s.byteLength <= wideEnd) continue;
      wideEnd = Math.max(wideEnd, s.offset + s.byteLength);
    }
    unique.push(s);
  }
  if (limited)
    warnings.push(
      "String output reached 50,000 runs or 4 MiB of preview text; later strings were not retained.",
    );
  if (unique.some((s) => s.truncated))
    warnings.push(
      "Individual string previews are limited to 4,096 characters. Offsets and byte lengths still describe the full run.",
    );
  const is = (p, a) => a.every((n, i) => b[p + i] === n);
  let attempts = 0,
    work = 0,
    workLimited = false;
  function consume(n) {
    work += n;
    if (work > 200 * 1024 * 1024) {
      workLimited = true;
      throw Error("Validation budget reached.");
    }
  }
  function bounds(p, n) {
    if (p < 0 || p + n > b.length) throw Error("Truncated boundary.");
    consume(n);
  }
  function png(start) {
    let p = start + 8,
      chunks = 0,
      idat = 0;
    for (;;) {
      bounds(p, 12);
      const length = v.getUint32(p),
        type = String.fromCharCode(...b.subarray(p + 4, p + 8));
      if (!/^[A-Za-z]{4}$/.test(type) || ++chunks > 20000)
        throw Error("Invalid PNG chunk.");
      bounds(p + 8, length + 4);
      if (chunks === 1) {
        if (
          type !== "IHDR" ||
          length !== 13 ||
          !v.getUint32(p + 8) ||
          !v.getUint32(p + 12)
        )
          throw Error("Invalid PNG header.");
        const depth = b[p + 16],
          colour = b[p + 17],
          allowed = {
            0: [1, 2, 4, 8, 16],
            2: [8, 16],
            3: [1, 2, 4, 8],
            4: [8, 16],
            6: [8, 16],
          };
        if (
          !allowed[colour]?.includes(depth) ||
          b[p + 18] ||
          b[p + 19] ||
          b[p + 20] > 1
        )
          throw Error("Invalid PNG parameters.");
      } else if (type === "IHDR") throw Error("Duplicate PNG header.");
      let crc = 0xffffffff;
      for (let q = p + 4; q < p + 8 + length; q++)
        crc = crcTable[(crc ^ b[q]) & 255] ^ (crc >>> 8);
      if ((crc ^ 0xffffffff) >>> 0 !== v.getUint32(p + 8 + length))
        throw Error("PNG CRC mismatch.");
      p += 12 + length;
      if (type === "IDAT") idat += length;
      if (type === "IEND") {
        if (length || !idat) throw Error("PNG lacks image data or proper end.");
        return p;
      }
    }
  }
  function gif(start) {
    bounds(start, 13);
    if (!v.getUint16(start + 6, true) || !v.getUint16(start + 8, true))
      throw Error("Invalid GIF dimensions.");
    let p = start + 13,
      blocks = 0,
      images = 0;
    if (b[start + 10] & 128) {
      const n = 3 * 2 ** ((b[start + 10] & 7) + 1);
      bounds(p, n);
      p += n;
    }
    function subblocks() {
      let dataBytes = 0;
      for (;;) {
        bounds(p, 1);
        const n = b[p++];
        if (!n) return dataBytes;
        bounds(p, n);
        p += n;
        dataBytes += n;
        if (++blocks > 20000) throw Error("GIF block limit.");
      }
    }
    for (;;) {
      bounds(p, 1);
      const marker = b[p++];
      if (marker === 0x3b) {
        if (!images) throw Error("GIF has no image.");
        return p;
      }
      if (marker === 0x21) {
        bounds(p, 1);
        p++;
        subblocks();
      } else if (marker === 0x2c) {
        bounds(p, 9);
        if (!v.getUint16(p + 4, true) || !v.getUint16(p + 6, true))
          throw Error("Invalid GIF image dimensions.");
        const packed = b[p + 8];
        p += 9;
        if (packed & 128) {
          const n = 3 * 2 ** ((packed & 7) + 1);
          bounds(p, n);
          p += n;
        }
        bounds(p, 1);
        if (b[p] < 2 || b[p] > 8) throw Error("Invalid GIF LZW size.");
        p++;
        if (!subblocks()) throw Error("GIF image has no compressed data.");
        images++;
      } else throw Error("Invalid GIF block marker.");
      if (++blocks > 20000) throw Error("GIF block limit.");
    }
  }
  function jpeg(start) {
    let p = start + 2,
      sof = false,
      sos = false,
      markers = 0;
    for (;;) {
      bounds(p, 2);
      if (b[p++] !== 255) throw Error("JPEG marker missing.");
      while (b[p] === 255) {
        bounds(p, 1);
        p++;
      }
      bounds(p, 1);
      const marker = b[p++];
      if (marker === 0xd9) {
        if (!sof || !sos) throw Error("Incomplete JPEG.");
        return p;
      }
      if (marker === 0 || marker === 0xd8 || (marker >= 0xd0 && marker <= 0xd7))
        throw Error("Invalid standalone JPEG marker.");
      if (marker === 1) continue;
      bounds(p, 2);
      const size = v.getUint16(p);
      if (size < 2) throw Error("Invalid JPEG segment length.");
      bounds(p, size);
      if (
        [
          0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd,
          0xce, 0xcf,
        ].includes(marker)
      ) {
        if (
          size < 8 ||
          !v.getUint16(p + 3) ||
          !v.getUint16(p + 5) ||
          size !== 8 + 3 * b[p + 7]
        )
          throw Error("Invalid JPEG frame.");
        sof = true;
      }
      if (marker === 0xda) {
        if (!sof || size < 6 || size !== 6 + 2 * b[p + 2])
          throw Error("Invalid JPEG scan.");
        sos = true;
        p += size;
        for (;;) {
          bounds(p, 1);
          if (b[p] !== 255) {
            p++;
            continue;
          }
          bounds(p, 2);
          if (b[p + 1] === 0 || (b[p + 1] >= 0xd0 && b[p + 1] <= 0xd7)) {
            p += 2;
            continue;
          }
          break;
        }
      } else p += size;
      if (++markers > 100000) throw Error("JPEG marker limit.");
    }
  }
  const signatures = [
    {
      type: "PNG",
      ext: "png",
      signature: [137, 80, 78, 71, 13, 10, 26, 10],
      validate: png,
    },
    { type: "GIF", ext: "gif", signature: [71, 73, 70, 56], validate: gif },
    { type: "JPEG", ext: "jpg", signature: [255, 216, 255], validate: jpeg },
    { type: "PDF", signature: [37, 80, 68, 70, 45] },
    { type: "ZIP", signature: [80, 75, 3, 4] },
    { type: "MZ / possible PE", signature: [77, 90] },
  ];
  for (let p = 0; p < b.length; p++) {
    if (hits.length >= 1000) {
      warnings.push(
        "Signature scan reached 1,000 hits; later hits were not retained.",
      );
      break;
    }
    if (![137, 71, 255, 37, 80, 77].includes(b[p])) continue;
    for (const s of signatures)
      if (is(p, s.signature)) {
        if (
          s.type === "GIF" &&
          !is(p, [71, 73, 70, 56, 55, 97]) &&
          !is(p, [71, 73, 70, 56, 57, 97])
        )
          continue;
        const hit = {
          offset: p,
          offsetHex: hex(p),
          type: s.type,
          status: "Candidate only",
          reason:
            "Signature found; this format has no validated end-boundary parser.",
          extractable: false,
        };
        if (s.validate) {
          if (attempts++ >= 500 || workLimited) {
            hit.reason = "Validation limit reached; no extraction offered.";
          } else
            try {
              const end = s.validate(p);
              hit.end = end;
              hit.size = end - p;
              hit.extension = s.ext;
              hit.status = "Boundaries validated";
              hit.extractable = true;
              hit.reason =
                s.type === "PNG"
                  ? "PNG chunk boundaries and CRCs validated. Pixels are not decoded."
                  : `${s.type} marker/block boundaries validated. Image data is not decoded.`;
            } catch (e) {
              hit.reason = workLimited
                ? "Validation byte budget reached; no extraction offered."
                : e.message;
            }
        }
        hits.push(hit);
        break;
      }
  }
  if (workLimited)
    warnings.push(
      "Carving validation reached its 200 MiB work budget. Remaining signatures are candidates only.",
    );
  warnings.push(
    "Strings cover printable ASCII and Latin-1 UTF-16LE/BE runs, not every Unicode script. Signature matches and validated boundaries do not establish file safety or successful image decoding.",
  );
  return {
    kind: "binary",
    summary: {
      bytes: b.length,
      strings: unique.length,
      signatureHits: hits.length,
      extractable: hits.filter((x) => x.extractable).length,
      minLength,
    },
    strings: unique,
    hits,
    warnings,
  };
}
