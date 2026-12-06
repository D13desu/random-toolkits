import { test } from "node:test";
import assert from "node:assert/strict";
import { readFile, stat } from "node:fs/promises";
import {
  WASMagic,
  WASMagicFlags,
} from "../browser/node_modules/wasmagic/dist/index.js";
import { identifyWithLibmagic, LIBMAGIC_ENGINE } from "../inspect/libmagic.mjs";
import { magicSamples } from "./fixtures/magic-samples.mjs";
const engine = await WASMagic.create({
  flags:
    WASMagicFlags.NONE | WASMagicFlags.ERROR | WASMagicFlags.NO_COMPRESS_FORK,
});
for (const sample of magicSamples)
  test(`Full libmagic database identifies ${sample.expected} without filename hints`, async () => {
    const result = await identifyWithLibmagic(sample.bytes, async () => engine);
    assert.match(result.description, sample.expected);
    assert.equal(result.engine, LIBMAGIC_ENGINE);
    assert.equal(result.inputBytes, sample.bytes.length);
  });
test("Empty or failing engine results are errors, never invented matches", async () => {
  await assert.rejects(
    identifyWithLibmagic(new Uint8Array(), async () => ({
      detect: () => null,
    })),
    /no identification/,
  );
  await assert.rejects(
    identifyWithLibmagic(new Uint8Array(), async () => {
      throw Error("load failed");
    }),
    /load failed/,
  );
});
test("Bundled WASM exactly matches the pinned dependency; full database and licenses are shipped", async () => {
  const source = await readFile(
    new URL(
      "../browser/node_modules/wasmagic/dist/libmagic-wrapper.wasm",
      import.meta.url,
    ),
  );
  assert.deepEqual(
    await readFile(
      new URL("../inspect/vendor/libmagic-wrapper.wasm", import.meta.url),
    ),
    source,
  );
  const license = await readFile(
    new URL("../inspect/vendor/LICENSE-libmagic.txt", import.meta.url),
    "utf8",
  );
  assert.match(license, /WASMagic 1.0.12/);
  assert.match(license, /libmagic \/ file 5.48/);
  assert.ok(
    (await stat(new URL("../inspect/vendor/libmagic.mjs", import.meta.url)))
      .size < 150000,
  );
});
