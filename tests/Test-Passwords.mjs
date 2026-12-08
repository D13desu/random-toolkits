import { test } from "node:test";
import assert from "node:assert/strict";
import {
  generatePasswords,
  compileRules,
  CLASSES,
} from "../password/generator.mjs";
test("fixed blocks, repeated required digits and minima are honoured", () => {
  const rules = {
    length: 28,
    count: 20,
    fixed: [
      { text: "string", position: 3 },
      { text: "END", position: "end" },
    ],
    required: "007",
    exclude: "Il",
    minimum: { lower: 5, upper: 4, digits: 5, symbols: 2 },
  };
  for (const password of generatePasswords(rules)) {
    assert.equal(password.length, 28);
    assert.equal(password.slice(2, 8), "string");
    assert.ok(password.endsWith("END"));
    assert.ok(!/[Il]/.test(password));
    assert.ok([...password].filter((c) => c === "0").length >= 2);
    assert.ok(password.includes("7"));
    for (const [key, min] of Object.entries(rules.minimum))
      assert.ok(
        [...password].filter((c) => CLASSES[key].includes(c)).length >= min,
      );
  }
});
test("impossible and conflicting rules reject before generation", () => {
  for (const rules of [
    { length: 3 },
    { count: 21 },
    {
      fixed: [
        { text: "abc", position: 2 },
        { text: "xyz", position: 3 },
      ],
    },
    { fixed: [{ text: "string", position: 19 }] },
    { exclude: "0", required: "0" },
    { extra: "é" },
    { length: 4, required: "00000" },
    { enabled: {}, extra: "" },
  ])
    assert.throws(() => generatePasswords(rules));
  assert.throws(() => generatePasswords({}, {}), /randomness/);
});
test("fixed text counts toward minima and matching overlaps are accepted", () => {
  const rules = {
    length: 4,
    fixed: [
      { text: "aB1!", position: "start" },
      { text: "1!", position: 3 },
    ],
  };
  assert.equal(generatePasswords(rules)[0], "aB1!");
  assert.equal(compileRules(rules).fixed.filter((c) => c === null).length, 0);
});
test("custom alphabet and crypto rejection sampling", () => {
  let calls = 0;
  const crypto = {
    getRandomValues: (b) => {
      b[0] = calls++ === 0 ? 0xffffffff : 0;
      return b;
    },
  };
  const rules = { length: 4, enabled: {}, extra: "xyz" };
  const [password] = generatePasswords(rules, crypto);
  assert.equal(password, "xxxx");
  assert.ok(calls > 4, "Out-of-range random word is rejected");
});

test("templates preserve literal prefix/suffix while defaults exclude / @ & % $ from generated characters", () => {
  for (const template of [
    "!potato<placeholder>",
    "<placeholder>!potato",
    "/@&%$<placeholder>007",
  ]) {
    const [prefix, suffix] = template.split("<placeholder>");
    for (const password of generatePasswords({ template, count: 20 })) {
      assert.ok(password.startsWith(prefix));
      assert.ok(password.endsWith(suffix));
      const random = password.slice(
        prefix.length,
        password.length - suffix.length || undefined,
      );
      assert.equal(random.length, 8);
      assert.ok(!/[\/@&%$]/.test(random));
    }
  }
  assert.throws(
    () => generatePasswords({ template: "no marker" }),
    /exactly one/,
  );
  assert.throws(
    () => generatePasswords({ template: "<placeholder><placeholder>" }),
    /exactly one/,
  );
  assert.throws(() => generatePasswords({ required: "@" }), /excluded/);
  assert.ok(generatePasswords({ exclude: "", required: "@" })[0].includes("@"));
});

test("default generated length is eight", () => {
  assert.equal(generatePasswords()[0].length, 8);
});

test("easy symbols and other special characters can be selected independently", () => {
  assert.equal(CLASSES.easySymbols, "-+.*_?=");
  assert.ok(
    [...CLASSES.easySymbols].every((c) => !CLASSES.symbols.includes(c)),
  );
  for (const password of generatePasswords({
    enabled: { easySymbols: true },
    count: 20,
  }))
    assert.ok([...password].every((c) => CLASSES.easySymbols.includes(c)));
  for (const password of generatePasswords({
    enabled: { symbols: true },
    count: 20,
  }))
    assert.ok(
      [...password].every(
        (c) => CLASSES.symbols.includes(c) && !"/@&%$".includes(c),
      ),
    );
  for (const password of generatePasswords({
    length: 12,
    minimum: { easySymbols: 3, symbols: 2 },
    count: 20,
  })) {
    assert.ok(
      [...password].filter((c) => CLASSES.easySymbols.includes(c)).length >= 3,
    );
    assert.ok(
      [...password].filter((c) => CLASSES.symbols.includes(c)).length >= 2,
    );
  }
});
