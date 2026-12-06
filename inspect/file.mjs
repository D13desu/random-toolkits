const hex = (n) => "0x" + BigInt(n).toString(16).toUpperCase();
export function inspectFile(buffer, name = "") {
  const bytes = new Uint8Array(buffer),
    view = new DataView(buffer),
    warnings = [];
  const need = (o, n) => {
    if (!Number.isSafeInteger(o) || o < 0 || o + n > bytes.length)
      throw Error(`Out-of-bounds structure at ${hex(Math.max(0, o))}.`);
  };
  const u16 = (o) => (need(o, 2), view.getUint16(o, true)),
    u32 = (o) => (need(o, 4), view.getUint32(o, true));
  const ascii = (o, n) => {
    need(o, n);
    return Array.from(bytes.subarray(o, o + n), (b) =>
      b >= 32 && b < 127 ? String.fromCharCode(b) : ".",
    ).join("");
  };
  const starts = (signature, o = 0) =>
    signature.every((b, i) => bytes[o + i] === b);
  const result = {
    name,
    size: bytes.length,
    format: "Unknown binary",
    confidence: "unknown",
    extensions: [],
    warnings,
    preview: Array.from(
      bytes.subarray(0, 256),
      (b, i) =>
        (i % 16 === 0 ? "\n" + i.toString(16).padStart(8, "0") + "  " : "") +
        b.toString(16).padStart(2, "0") +
        " ",
    )
      .join("")
      .trim(),
  };
  const signatures = [
    ["PNG image", [137, 80, 78, 71, 13, 10, 26, 10], ["png"]],
    ["JPEG image", [255, 216, 255], ["jpg", "jpeg"]],
    ["GIF image", [71, 73, 70, 56], ["gif"]],
    ["PDF document", [37, 80, 68, 70, 45], ["pdf"]],
    ["Windows Event Log", [69, 108, 102, 70, 105, 108, 101, 0], ["evtx"]],
    [
      "SQLite database",
      [83, 81, 76, 105, 116, 101, 32, 102, 111, 114, 109, 97, 116, 32, 51, 0],
      ["db", "sqlite", "sqlite3"],
    ],
    [
      "OLE / Compound File container",
      [208, 207, 17, 224, 161, 177, 26, 225],
      ["msg", "doc", "xls", "ppt", "msi"],
    ],
    ["ELF executable/object", [127, 69, 76, 70], ["elf", "so"]],
    ["7-Zip archive", [55, 122, 188, 175, 39, 28], ["7z"]],
    ["RAR archive", [82, 97, 114, 33, 26, 7], ["rar"]],
    ["Gzip stream", [31, 139], ["gz", "tgz"]],
    ["Bzip2 stream", [66, 90, 104], ["bz2"]],
    ["XZ stream", [253, 55, 122, 88, 90, 0], ["xz"]],
    ["CAB archive", [77, 83, 67, 70], ["cab"]],
    ["WIM image", [77, 83, 87, 73, 77, 0, 0, 0], ["wim", "esd"]],
    ["FLAC audio", [102, 76, 97, 67], ["flac"]],
    ["Ogg container", [79, 103, 103, 83], ["ogg", "opus"]],
    ["ID3-tagged audio", [73, 68, 51], ["mp3"]],
    ["TIFF image", [73, 73, 42, 0], ["tif", "tiff"]],
    ["TIFF image", [77, 77, 0, 42], ["tif", "tiff"]],
    ["Mach-O binary", [207, 250, 237, 254], []],
    ["Mach-O binary", [206, 250, 237, 254], []],
    ["Mach-O binary", [254, 237, 250, 207], []],
    ["Mach-O binary", [254, 237, 250, 206], []],
  ];
  function identify(format, extensions, confidence = "signature") {
    Object.assign(result, { format, extensions, confidence });
  }
  for (const [format, signature, extensions] of signatures)
    if (starts(signature)) {
      identify(format, extensions);
      break;
    }
  if (starts([82, 73, 70, 70]) && bytes.length >= 12) {
    const kind = ascii(8, 4);
    if (kind === "WEBP") identify("WebP image", ["webp"]);
    else if (kind === "WAVE") identify("WAV audio", ["wav"]);
    else if (kind === "AVI ") identify("AVI video", ["avi"]);
  }
  if (starts([80, 75, 3, 4]) || starts([80, 75, 5, 6])) {
    identify("ZIP archive", ["zip"]);
    try {
      let end = -1;
      for (
        let p = bytes.length - 22;
        p >= Math.max(0, bytes.length - 65557);
        p--
      )
        if (u32(p) === 0x06054b50 && p + 22 + u16(p + 20) === bytes.length) {
          end = p;
          break;
        }
      if (end < 0) throw Error("ZIP end directory not found.");
      const count = u16(end + 10),
        length = u32(end + 12),
        offset = u32(end + 16);
      if (
        u16(end + 4) ||
        u16(end + 6) ||
        count !== u16(end + 8) ||
        count === 65535 ||
        offset === 0xffffffff
      )
        throw Error("Multi-disk / ZIP64 subtype inspection is unsupported.");
      if (count > 10000 || length > 2 * 1024 * 1024)
        throw Error("ZIP directory exceeds inspection limits.");
      need(offset, length);
      if (offset + length > end) throw Error("Invalid ZIP directory range.");
      let p = offset;
      const names = new Set();
      for (let i = 0; i < count; i++) {
        need(p, 46);
        if (u32(p) !== 0x02014b50) throw Error("Invalid ZIP directory entry.");
        const n = u16(p + 28),
          total = 46 + n + u16(p + 30) + u16(p + 32);
        if (p + total > offset + length)
          throw Error("Truncated ZIP directory entry.");
        names.add(ascii(p + 46, n));
        p += total;
      }
      result.zip = { entries: count };
      for (const [marker, format, ext] of [
        [
          "word/document.xml",
          "ZIP with Word OOXML markers",
          ["docx", "docm", "dotx", "dotm"],
        ],
        [
          "xl/workbook.xml",
          "ZIP with Excel OOXML markers",
          ["xlsx", "xlsm", "xltx", "xltm"],
        ],
        [
          "ppt/presentation.xml",
          "ZIP with PowerPoint OOXML markers",
          ["pptx", "pptm", "potx", "potm", "ppsx", "ppsm"],
        ],
      ])
        if (names.has("[Content_Types].xml") && names.has(marker))
          identify(format, ext);
      if (names.has("AndroidManifest.xml") && names.has("classes.dex"))
        identify("Android APK container", ["apk"]);
      else if (names.has("META-INF/MANIFEST.MF"))
        identify("Java JAR container", ["jar"]);
      else if (names.has("mimetype") && names.has("META-INF/container.xml"))
        identify("ZIP with EPUB markers", ["epub"]);
    } catch (e) {
      warnings.push(e.message);
    }
  }
  if (starts([77, 90])) {
    identify("DOS MZ executable", ["exe", "com"]);
    try {
      result.pe = parsePe();
      identify("Windows Portable Executable", [
        "exe",
        "dll",
        "sys",
        "ocx",
        "scr",
        "cpl",
        "efi",
      ]);
    } catch (e) {
      warnings.push("PE metadata: " + e.message);
    }
  }
  if (result.confidence === "unknown") {
    if (!bytes.length) identify("Empty file", [], "heuristic");
    else if (starts([255, 254]) || starts([254, 255]))
      identify("UTF-16 text (BOM)", [], "heuristic");
    else {
      try {
        const text = new TextDecoder("utf-8", { fatal: true }).decode(
          bytes.subarray(0, Math.min(bytes.length, 65536)),
          { stream: bytes.length > 65536 },
        );
        if (!/[\x00-\x08\x0b\x0e-\x1f]/.test(text))
          identify(
            text.startsWith("#!")
              ? "Text / script (shebang)"
              : "UTF-8 / ASCII text",
            [],
            "heuristic",
          );
      } catch {}
    }
  }
  const ext = name.includes(".") ? name.split(".").pop().toLowerCase() : "";
  result.extensionCheck = result.extensions.length
    ? result.extensions.includes(ext)
      ? "Extension agrees with signature family."
      : "Extension differs from the identified signature family; inspect context."
    : "No extension verdict for this format.";
  return result;
  function parsePe() {
    need(0, 64);
    const base = u32(60);
    need(base, 24);
    if (u32(base) !== 0x4550)
      throw Error("MZ header has no valid PE signature.");
    const machine = u16(base + 4),
      count = u16(base + 6),
      timestamp = u32(base + 8),
      optSize = u16(base + 20),
      opt = base + 24;
    need(opt, optSize);
    const magic = u16(opt),
      wide = magic === 0x20b;
    if (![0x10b, 0x20b].includes(magic))
      throw Error("Unsupported optional header.");
    const min = wide ? 112 : 96;
    if (optSize < min || count > 96)
      throw Error("Invalid optional header or more than 96 sections.");
    const imageBase = wide
        ? view.getBigUint64(opt + 24, true)
        : BigInt(u32(opt + 28)),
      headerSize = u32(opt + 60),
      sections = [];
    const pe = {
      architecture:
        {
          0x14c: "x86",
          0x8664: "x64",
          0xaa64: "ARM64",
          0xa641: "ARM64EC",
          0x1c4: "ARM Thumb-2",
        }[machine] || hex(machine),
      kind: wide ? "PE32+" : "PE32",
      imageBase: hex(imageBase),
      entryRva: hex(u32(opt + 16)),
      imageSize: u32(opt + 56),
      subsystem:
        {
          1: "Native",
          2: "Windows GUI",
          3: "Windows console",
          10: "EFI application",
        }[u16(opt + 68)] || u16(opt + 68),
      coffCharacteristics: hex(u16(base + 22)),
      dllCharacteristics: hex(u16(opt + 70)),
      reportedTimestamp:
        timestamp && timestamp !== 0xffffffff
          ? new Date(timestamp * 1000).toISOString()
          : "Unset",
      sections,
      imports: [],
      delayImports: [],
      exports: [],
      resources: [],
      certificates: [],
      signature:
        "No embedded certificate table. Catalog signatures are not checked.",
    };
    for (let i = 0; i < count; i++) {
      const o = opt + optSize + i * 40;
      need(o, 40);
      const rawSize = u32(o + 16),
        rawOffset = u32(o + 20),
        flags = u32(o + 36),
        rva = u32(o + 12),
        virtualSize = u32(o + 8);
      if (rawSize) need(rawOffset, rawSize);
      const size = Math.min(rawSize, 262144),
        frequencies = new Uint32Array(256);
      for (let j = rawOffset; j < rawOffset + size; j++)
        frequencies[bytes[j]]++;
      let entropy = 0;
      for (const f of frequencies)
        if (f) {
          const p = f / size;
          entropy -= p * Math.log2(p);
        }
      sections.push({
        name: ascii(o, 8).replace(/\.+$/, ""),
        rva,
        virtualSize,
        rawOffset,
        rawSize,
        permissions:
          (flags & 0x40000000 ? "R" : "-") +
          (flags & 0x80000000 ? "W" : "-") +
          (flags & 0x20000000 ? "X" : "-"),
        entropy: Number(entropy.toFixed(3)),
        entropySampleBytes: size,
      });
    }
    function map(rva, size = 1) {
      if (rva < headerSize && rva + size <= Math.min(headerSize, bytes.length))
        return { offset: rva, end: Math.min(headerSize, bytes.length) };
      for (const s of sections)
        if (rva >= s.rva && rva + size <= s.rva + s.rawSize) {
          const offset = s.rawOffset + rva - s.rva;
          need(offset, size);
          return { offset, end: s.rawOffset + s.rawSize };
        }
      throw Error("RVA " + hex(rva) + " has no file-backed range.");
    }
    function string(rva) {
      const { offset, end } = map(rva);
      let p = offset;
      while (p < Math.min(end, offset + 512) && bytes[p]) p++;
      if (p >= Math.min(end, offset + 512))
        throw Error("Unterminated PE string.");
      return ascii(offset, p - offset);
    }
    const dirCount = Math.min(
      u32(opt + (wide ? 108 : 92)),
      16,
      Math.floor((optSize - min) / 8),
    );
    function dir(index) {
      if (index >= dirCount) return null;
      const p = opt + min + index * 8,
        rva = u32(p),
        size = u32(p + 4);
      return rva && size ? { rva, size } : null;
    }
    function attempt(label, fn) {
      try {
        fn();
      } catch (e) {
        warnings.push(label + ": " + e.message);
      }
    }
    const entry = u32(opt + 16);
    attempt("Entry point", () => {
      pe.entryFileOffset = hex(map(entry).offset);
      pe.entryVA = hex(imageBase + BigInt(entry));
    });
    for (const s of sections)
      if (s.permissions === "RWX")
        warnings.push(
          "Section " + s.name + " is readable, writable and executable.",
        );
    let totalSymbols = 0;
    function symbols(rva, output) {
      for (let i = 0; i < 4096; i++) {
        const pos = map(rva + i * (wide ? 8 : 4), wide ? 8 : 4).offset;
        const value = wide ? view.getBigUint64(pos, true) : BigInt(u32(pos));
        if (!value) return;
        if (++totalSymbols > 4096) throw Error("Import symbol limit reached.");
        const ordinal = wide ? 0x8000000000000000n : 0x80000000n;
        if (value & ordinal) output.push("#" + Number(value & 65535n));
        else {
          if (value > 0xffffffffn) throw Error("Invalid import name RVA.");
          map(Number(value), 2);
          output.push(string(Number(value) + 2));
        }
      }
      throw Error("Import symbol limit reached.");
    }
    attempt("Imports", () => {
      const d = dir(1);
      if (!d) return;
      for (let i = 0; i < Math.min(512, Math.floor(d.size / 20)); i++) {
        const p = map(d.rva + i * 20, 20).offset;
        if (!u32(p) && !u32(p + 12) && !u32(p + 16)) return;
        const item = { library: string(u32(p + 12)), symbols: [] };
        pe.imports.push(item);
        symbols(u32(p) || u32(p + 16), item.symbols);
      }
      throw Error("Import descriptor limit or missing terminator.");
    });
    attempt("Delay imports", () => {
      const d = dir(13);
      if (!d) return;
      for (let i = 0; i < Math.min(512, Math.floor(d.size / 32)); i++) {
        const p = map(d.rva + i * 32, 32).offset;
        if (!u32(p) && !u32(p + 4)) return;
        const toRva = (v) => {
          const n = u32(p) & 1 ? BigInt(v) : BigInt(v) - imageBase;
          if (n < 0n || n > 0xffffffffn)
            throw Error("Invalid delay-import address.");
          return Number(n);
        };
        const item = { library: string(toRva(u32(p + 4))), symbols: [] };
        pe.delayImports.push(item);
        symbols(toRva(u32(p + 16) || u32(p + 12)), item.symbols);
      }
      throw Error("Delay import descriptor limit.");
    });
    attempt("Exports", () => {
      const d = dir(0);
      if (!d) return;
      const p = map(d.rva, 40).offset,
        n = u32(p + 20),
        names = u32(p + 24),
        ordBase = u32(p + 16);
      if (n > 4096 || names > 4096) throw Error("Export limit reached.");
      const labels = new Map();
      for (let i = 0; i < names; i++) {
        const ordinal = u16(map(u32(p + 36) + i * 2, 2).offset);
        if (ordinal >= n) throw Error("Invalid export ordinal.");
        labels.set(ordinal, string(u32(map(u32(p + 32) + i * 4, 4).offset)));
      }
      for (let i = 0; i < n; i++) {
        const rva = u32(map(u32(p + 28) + i * 4, 4).offset);
        if (rva)
          pe.exports.push({
            name: labels.get(i) || "",
            ordinal: ordBase + i,
            rva: hex(rva),
            forwarded: rva >= d.rva && rva < d.rva + d.size ? string(rva) : "",
          });
      }
    });
    attempt("Resources", () => {
      const d = dir(2);
      if (!d) return;
      let visited = 0,
        previewBytes = 0;
      const stack = new Set();
      const resource = (relative, length) => {
        if (relative < 0 || relative + length > d.size)
          throw Error("Resource directory range is invalid.");
        return map(d.rva + relative, length).offset;
      };
      function walk(rel, path, depth) {
        if (depth > 8 || ++visited > 4096 || stack.has(rel))
          throw Error("Resource depth, cycle or entry limit.");
        stack.add(rel);
        const p = resource(rel, 16),
          n = u16(p + 12) + u16(p + 14);
        if (n > 1024) throw Error("Resource entry limit.");
        for (let i = 0; i < n; i++) {
          const e = resource(rel + 16 + i * 8, 8),
            label = u32(e),
            target = u32(e + 4);
          let key = label;
          if (label & 0x80000000) {
            const no = label & 0x7fffffff,
              len = u16(resource(no, 2));
            if (len > 1024) throw Error("Resource name limit.");
            key = new TextDecoder("utf-16le").decode(
              bytes.subarray(
                resource(no + 2, len * 2),
                resource(no + 2, len * 2) + len * 2,
              ),
            );
          }
          const next = [...path, key];
          if (target & 0x80000000) walk(target & 0x7fffffff, next, depth + 1);
          else {
            if (pe.resources.length >= 1024)
              throw Error("Resource count limit.");
            const data = resource(target, 16),
              size = u32(data + 4),
              off = map(u32(data), size).offset,
              item = {
                path: next,
                type:
                  {
                    1: "Cursor",
                    2: "Bitmap",
                    3: "Icon",
                    6: "String",
                    10: "Raw data",
                    14: "Icon group",
                    16: "Version",
                    24: "Manifest",
                  }[next[0]] || next[0],
                size,
                codepage: u32(data + 8),
              };
            if (
              next[0] === 24 &&
              size <= 65536 &&
              previewBytes + size <= 4 * 1024 * 1024
            )
              item.text = new TextDecoder(
                starts([255, 254], off) ? "utf-16le" : "utf-8",
              ).decode(bytes.subarray(off, off + size));
            if (
              next[0] === 16 &&
              size <= 1048576 &&
              previewBytes + size <= 4 * 1024 * 1024
            ) {
              item.versionStrings = [];
              let nodes = 0;
              function version(pos, end, depth) {
                if (depth > 8 || ++nodes > 4096 || pos + 6 > end) return;
                const len = u16(pos),
                  valueLen = u16(pos + 2),
                  type = u16(pos + 4);
                if (len < 6 || pos + len > end) return;
                let k = pos + 6;
                while (k + 2 <= pos + len && u16(k)) k += 2;
                if (k + 2 > pos + len) return;
                const key = new TextDecoder("utf-16le").decode(
                  bytes.subarray(pos + 6, k),
                );
                let value = (k + 2 + 3) & ~3;
                const vbytes = type === 1 ? valueLen * 2 : valueLen;
                if (value + vbytes > pos + len) return;
                if (type === 1 && valueLen)
                  item.versionStrings.push({
                    key,
                    value: new TextDecoder("utf-16le")
                      .decode(bytes.subarray(value, value + vbytes))
                      .replace(/\0+$/, ""),
                  });
                if (
                  key === "VS_VERSION_INFO" &&
                  vbytes >= 52 &&
                  u32(value) === 0xfeef04bd
                ) {
                  const ver = (o) =>
                    [u16(o + 2), u16(o), u16(o + 6), u16(o + 4)].join(".");
                  item.fileVersion = ver(value + 8);
                  item.productVersion = ver(value + 16);
                }
                let child = (value + vbytes + 3) & ~3;
                while (child + 6 <= pos + len) {
                  const childLen = u16(child);
                  if (childLen < 6) break;
                  version(child, pos + len, depth + 1);
                  child = (child + childLen + 3) & ~3;
                }
              }
              version(off, off + size, 0);
            }
            if (item.text !== undefined || item.versionStrings)
              previewBytes += size;
            else if ([16, 24].includes(next[0]))
              item.preview =
                "Omitted: resource size or aggregate 4 MiB preview limit.";
            pe.resources.push(item);
          }
        }
        stack.delete(rel);
      }
      walk(0, [], 0);
    });
    const certificate = dir(4);
    if (certificate) {
      pe.signature = "Certificate table declared but invalid / unreadable.";
      attempt("Certificate table", () => {
        need(certificate.rva, certificate.size);
        let p = certificate.rva,
          end = p + certificate.size;
        while (p + 8 <= end) {
          if (pe.certificates.length >= 128)
            throw Error("Certificate count limit.");
          const length = u32(p);
          if (length < 8 || p + length > end)
            throw Error("Invalid WIN_CERTIFICATE length.");
          pe.certificates.push({
            offset: p,
            size: length,
            revision: hex(u16(p + 4)),
            type:
              u16(p + 6) === 2
                ? "PKCS#7 SignedData (unverified)"
                : hex(u16(p + 6)),
          });
          p += Math.ceil(length / 8) * 8;
        }
        if (p !== end)
          throw Error("Certificate table alignment / trailing bytes.");
        pe.signature = pe.certificates.length
          ? "Embedded certificate table present; validity, trust and revocation NOT verified."
          : "Empty certificate table.";
      });
    }
    attempt("Debug directory", () => {
      const d = dir(6);
      if (!d) return;
      for (let i = 0; i < Math.min(256, Math.floor(d.size / 28)); i++)
        if (u32(map(d.rva + i * 28, 28).offset + 12) === 16) {
          pe.reportedTimestamp += " (reproducible build: may be a hash)";
          break;
        }
    });
    return pe;
  }
}
