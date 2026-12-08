import { test } from "node:test";
import assert from "node:assert/strict";
import { compareReports } from "../gpo/parser.mjs";
const scope = (gpos = [], settings = []) => ({
  name: "Computer",
  context: { Name: "PC" },
  gpos,
  settings,
  extensions: ["RegistrySettings"],
});
test("matches GPO identity and exposes winning-origin changes", () => {
  const setting = {
    key: "policy1",
    name: "Policy",
    value: ["Enabled"],
    winningGpos: [{ id: "one" }],
  };
  const a = {
      scopes: [
        scope(
          [
            {
              key: "guid",
              name: "Baseline",
              status: { AccessDenied: "false" },
            },
          ],
          [setting],
        ),
      ],
    },
    b = {
      scopes: [
        scope(
          [{ key: "guid", name: "Baseline", status: { AccessDenied: "true" } }],
          [{ ...setting, winningGpos: [{ id: "two" }] }],
        ),
      ],
    };
  const diff = compareReports(a, b);
  assert.equal(diff.length, 2);
  assert.ok(diff.every((r) => r.status === "Changed"));
  assert.equal(diff[1].after[0].winningGpos[0].id, "two");
});
test("missing scope is coverage evidence, duplicates retain all records, order is ignored", () => {
  const row = { key: "duplicate", name: "Policy", value: "a" },
    other = { ...row, value: "b" };
  assert.deepEqual(
    compareReports(
      { scopes: [scope([], [row, other])] },
      { scopes: [scope([], [other, row])] },
    ),
    [],
  );
  assert.equal(
    compareReports({ scopes: [scope()] }, { scopes: [] })[0].kind,
    "Coverage",
  );
  const diff = compareReports(
    { scopes: [scope([], [row, other])] },
    { scopes: [scope([], [row])] },
  );
  assert.equal(diff[0].before.length, 2);
  assert.equal(diff[0].after.length, 1);
});
