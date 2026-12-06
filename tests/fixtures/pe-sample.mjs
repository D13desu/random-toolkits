// Synthetic PE metadata only. Contains no executable instructions or third-party files.
export function samplePe(wide = false) {
  const b = new ArrayBuffer(4096),
    v = new DataView(b),
    a = new Uint8Array(b),
    put = (p, s) => a.set(new TextEncoder().encode(s), p),
    u16 = (p, n) => v.setUint16(p, n, true),
    u32 = (p, n) => v.setUint32(p, n, true);
  put(0, "MZ");
  u32(60, 128);
  put(128, "PE\0\0");
  u16(132, wide ? 0x8664 : 0x14c);
  u16(134, 1);
  u16(148, wide ? 240 : 224);
  u16(150, 0x102);
  const o = 152,
    min = wide ? 112 : 96;
  u16(o, wide ? 0x20b : 0x10b);
  u32(o + 16, 0x1000);
  if (wide) v.setBigUint64(o + 24, 0x140000000n, true);
  else u32(o + 28, 0x400000);
  u32(o + 56, 0x2000);
  u32(o + 60, 512);
  u16(o + 68, 3);
  u32(o + (wide ? 108 : 92), 16);
  const s = o + (wide ? 240 : 224);
  put(s, ".data");
  u32(s + 8, 3072);
  u32(s + 12, 0x1000);
  u32(s + 16, 3072);
  u32(s + 20, 512);
  u32(s + 36, 0xc0000040);
  const r = (off) => 0x1000 + off - 512,
    dir = (i, off, len) => {
      u32(o + min + i * 8, r(off));
      u32(o + min + i * 8 + 4, len);
    };
  dir(1, 512, 40);
  u32(512, r(600));
  u32(524, r(580));
  u32(528, r(600));
  put(580, "KERNEL32.dll\0");
  if (wide) {
    v.setBigUint64(600, BigInt(r(640)), true);
    v.setBigUint64(608, 0x8000000000000007n, true);
  } else {
    u32(600, r(640));
    u32(604, 0x80000007);
  }
  put(642, "CreateFileW\0");
  dir(0, 700, 160);
  u32(716, 1);
  u32(720, 1);
  u32(724, 1);
  u32(728, r(760));
  u32(732, r(764));
  u32(736, r(768));
  u32(760, r(900));
  u32(764, r(780));
  u16(768, 0);
  put(780, "ExampleExport\0");
  dir(2, 1024, 200);
  u16(1038, 1);
  u32(1040, 24);
  u32(1044, 0x80000020);
  u16(1068 + 2, 1);
  u32(1072, 1);
  u32(1076, 0x80000040);
  u16(1088 + 14, 1);
  u32(1104, 1033);
  u32(1108, 96);
  u32(1120, r(1300));
  put(1300, "<assembly><description>Inert sample</description></assembly>");
  u32(1124, 59);
  u32(o + min + 4 * 8, 3584);
  u32(o + min + 4 * 8 + 4, 16);
  u32(3584, 16);
  u16(3588, 0x200);
  u16(3590, 2);
  a[3592] = 0x30;
  return b;
}
