export const LIBMAGIC_ENGINE = "libmagic 5.48 · WASMagic 1.0.12";
export const INSPECTION_TIMEOUT_MS = 45000;

// Kept injectable so Node checks can exercise the same adapter against the
// original pinned package, while browser checks exercise the bundled loader.
export async function identifyWithLibmagic(
  bytes,
  createEngine = async () => {
    const { WASMagic, WASMagicFlags } = await import("./vendor/libmagic.mjs");
    return WASMagic.create({
      flags:
        WASMagicFlags.NONE |
        WASMagicFlags.ERROR |
        WASMagicFlags.NO_COMPRESS_FORK,
      locateFile: () =>
        new URL("./vendor/libmagic-wrapper.wasm", import.meta.url).href,
    });
  },
) {
  const engine = await createEngine();
  const description = engine.detect(bytes);
  if (typeof description !== "string" || !description.trim())
    throw Error("libmagic returned no identification.");
  return {
    engine: LIBMAGIC_ENGINE,
    description: description.trim(),
    inputBytes: bytes.byteLength,
    database: "Bundled full default magic database",
    scope:
      "In-memory buffer detection; no decompression, device, filesystem or external-program checks. libmagic internal inspection limits apply.",
  };
}
