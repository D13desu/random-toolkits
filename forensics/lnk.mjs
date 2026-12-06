const CLSID = [1, 20, 2, 0, 0, 0, 0, 0, 192, 0, 0, 0, 0, 0, 0, 70];
export function parseLnk(buffer) {
  const b = new Uint8Array(buffer),
    v = new DataView(buffer),
    warnings = [];
  const need = (o, n, end = b.length) => {
    if (
      !Number.isSafeInteger(o) ||
      !Number.isSafeInteger(n) ||
      o < 0 ||
      n < 0 ||
      o + n > end ||
      end > b.length
    )
      throw Error("Truncated or out-of-range Shell Link structure.");
  };
  const u16 = (o) => (need(o, 2), v.getUint16(o, true)),
    u32 = (o) => (need(o, 4), v.getUint32(o, true));
  need(0, 76);
  if (u32(0) !== 76 || !CLSID.every((x, i) => b[i + 4] === x))
    throw Error("Not a Windows Shell Link (.lnk) header.");
  const ansi = new TextDecoder("windows-1252"),
    utf16 = new TextDecoder("utf-16le");
  function z(o, end, wide = false) {
    need(o, wide ? 2 : 1, end);
    let p = o,
      step = wide ? 2 : 1;
    while (p + step <= end && (wide ? u16(p) : b[p]) !== 0) {
      p += step;
      if (p - o > 65536) throw Error("Shell Link string exceeds 64 KiB.");
    }
    if (p + step > end) throw Error("Unterminated Shell Link string.");
    return (wide ? utf16 : ansi).decode(b.subarray(o, p));
  }
  const flagNames = {
    0: "HasLinkTargetIDList",
    1: "HasLinkInfo",
    2: "HasName",
    3: "HasRelativePath",
    4: "HasWorkingDir",
    5: "HasArguments",
    6: "HasIconLocation",
    7: "IsUnicode",
    8: "ForceNoLinkInfo",
    9: "HasExpString",
    13: "RunAsUser",
    14: "HasExpIcon",
    17: "RunWithShimLayer",
    18: "ForceNoLinkTrack",
    19: "EnableTargetMetadata",
    20: "DisableLinkPathTracking",
    21: "DisableKnownFolderTracking",
    22: "DisableKnownFolderAlias",
    23: "AllowLinkToLink",
    24: "UnaliasOnSave",
    25: "PreferEnvironmentPath",
    26: "KeepLocalIDListForUNCTarget",
  };
  const flags = u32(20),
    fileTime = (o) => {
      const n = v.getBigUint64(o, true);
      if (n === 0n) return null;
      const ms = n / 10000n - 11644473600000n;
      if (ms > 8640000000000000n || ms < -8640000000000000n)
        return "Out of Date range";
      return new Date(Number(ms)).toISOString();
    };
  const result = {
    kind: "lnk",
    header: {
      flags: "0x" + flags.toString(16),
      flagNames: Object.entries(flagNames)
        .filter(([bit]) => flags & (2 ** Number(bit)))
        .map(([, name]) => name),
      fileAttributes: "0x" + u32(24).toString(16),
      targetCreationTime: fileTime(28),
      targetAccessTime: fileTime(36),
      targetWriteTime: fileTime(44),
      reportedTargetSize: u32(52),
      iconIndex: v.getInt32(56, true),
      showCommand: u32(60),
      hotKey: "0x" + u16(64).toString(16),
    },
    target: {},
    strings: {},
    extraBlocks: [],
    warnings,
  };
  let p = 76;
  if (flags & 1) {
    const size = u16(p);
    need(p + 2, size);
    let q = p + 2,
      end = q + size,
      items = 0,
      terminated = false;
    while (q + 2 <= end) {
      const n = u16(q);
      if (!n) {
        q += 2;
        terminated = true;
        break;
      }
      if (n < 2) throw Error("Invalid target IDList item size.");
      need(q, n, end);
      q += n;
      if (++items > 4096) throw Error("Target IDList item limit exceeded.");
    }
    if (!terminated || q !== end)
      warnings.push("Target IDList terminator/length is inconsistent.");
    result.target.idList = {
      bytes: size,
      items,
      note: "Shell namespace IDs are not resolved on this device.",
    };
    p += 2 + size;
  }
  if (flags & 2) {
    const start = p,
      size = u32(p);
    need(start, size);
    if (size < 28) throw Error("Invalid LinkInfo size.");
    const end = start + size,
      header = u32(start + 4),
      infoFlags = u32(start + 8);
    if (header < 28 || header > size || (header > 28 && header < 36))
      throw Error("Invalid LinkInfo header size.");
    const rel = (offset, minimum = 1) => {
      if (offset < header) throw Error("LinkInfo offset overlaps its header.");
      need(start + offset, minimum, end);
      return start + offset;
    };
    const baseOff = u32(start + 16),
      suffixOff = u32(start + 24),
      wideBase = header >= 36 ? u32(start + 28) : 0,
      wideSuffix = header >= 36 ? u32(start + 32) : 0;
    const base = wideBase
        ? z(rel(wideBase, 2), end, true)
        : baseOff
          ? z(rel(baseOff), end)
          : "",
      suffix = wideSuffix
        ? z(rel(wideSuffix, 2), end, true)
        : suffixOff
          ? z(rel(suffixOff), end)
          : "";
    if (base) result.target.localBasePath = base;
    if (suffix) result.target.commonPathSuffix = suffix;
    if (infoFlags & 1) {
      const o = rel(u32(start + 12), 16),
        length = u32(o);
      need(o, length, end);
      if (length < 16) throw Error("Invalid VolumeID size.");
      const labelOffset = u32(o + 12),
        wide = labelOffset === 20;
      const offset = wide
        ? (need(o, 20, o + length), u32(o + 16))
        : labelOffset;
      if (offset < (wide ? 20 : 16))
        throw Error("Invalid VolumeID label offset.");
      result.target.volume = {
        driveType:
          {
            0: "Unknown",
            1: "No root directory",
            2: "Removable",
            3: "Fixed",
            4: "Remote",
            5: "CD-ROM",
            6: "RAM disk",
          }[u32(o + 4)] || u32(o + 4),
        serial:
          "0x" +
          u32(o + 8)
            .toString(16)
            .padStart(8, "0"),
        label: z(o + offset, o + length, wide),
      };
    }
    if (infoFlags & 2) {
      const o = rel(u32(start + 20), 20),
        length = u32(o);
      need(o, length, end);
      if (length < 20) throw Error("Invalid network-link size.");
      const net = u32(o + 8),
        device = u32(o + 12),
        wide = net > 20;
      if (wide && length < 28) throw Error("Invalid Unicode network header.");
      const networkString = (off, isWide = false) => {
        if (off < (wide ? 28 : 20))
          throw Error("Invalid network string offset.");
        return z(o + off, o + length, isWide);
      };
      const nw = wide ? u32(o + 20) : 0,
        dw = wide ? u32(o + 24) : 0;
      result.target.network = {
        share: nw ? networkString(nw, true) : networkString(net),
        device: dw
          ? networkString(dw, true)
          : device
            ? networkString(device)
            : "",
        provider: "0x" + u32(o + 16).toString(16),
      };
    }
    result.target.linkInfoFlags = "0x" + infoFlags.toString(16);
    p = end;
  }
  for (const [bit, key] of [
    [2, "description"],
    [3, "relativePath"],
    [4, "workingDirectory"],
    [5, "arguments"],
    [6, "iconLocation"],
  ])
    if (flags & (2 ** bit)) {
      const count = u16(p),
        length = count * (flags & 128 ? 2 : 1);
      need(p + 2, length);
      result.strings[key] = (flags & 128 ? utf16 : ansi).decode(
        b.subarray(p + 2, p + 2 + length),
      );
      p += 2 + length;
    }
  let terminal = false;
  for (let blocks = 0; p < b.length; blocks++) {
    if (blocks >= 256) throw Error("Shell Link extra-block limit exceeded.");
    const size = u32(p);
    if (!size) {
      p += 4;
      terminal = true;
      break;
    }
    if (size < 8) throw Error("Invalid extra-block size.");
    need(p, size);
    const signature = u32(p + 4),
      block = { signature: "0x" + signature.toString(16), size };
    if ([0xa0000001, 0xa0000007].includes(signature)) {
      if (size < 788) throw Error("Truncated environment/icon block.");
      block.type =
        signature === 0xa0000001 ? "Environment target" : "Environment icon";
      block.ansi = z(p + 8, p + 268);
      block.unicode = z(p + 268, p + 788, true);
      if (signature === 0xa0000001)
        result.target.environmentPath = block.unicode || block.ansi;
    } else if (signature === 0xa0000003) {
      if (size < 96) throw Error("Truncated tracker block.");
      block.type = "Tracker";
      block.machineID = z(p + 16, p + 32);
      block.trackerIDs = Array.from(b.subarray(p + 32, p + 96), (x) =>
        x.toString(16).padStart(2, "0"),
      ).join("");
    } else if (signature === 0xa000000b) {
      if (size < 28) throw Error("Truncated KnownFolder block.");
      block.type = "Known folder";
      block.folderIDBytes = Array.from(b.subarray(p + 8, p + 24), (x) =>
        x.toString(16).padStart(2, "0"),
      ).join("");
      block.idListOffset = u32(p + 24);
    } else block.type = "Other metadata (not decoded)";
    result.extraBlocks.push(block);
    p += size;
  }
  if (!terminal) warnings.push("No ExtraData terminal block found.");
  if (p < b.length)
    warnings.push(`${b.length - p} trailing bytes after the terminal block.`);
  warnings.push(
    "Paths, arguments and target timestamps are stored claims. Targets, shell IDs and environment variables are not resolved or executed; timestamps are not the shortcut file creation time.",
  );
  return result;
}
