import { generatePasswords, compileRules, CLASSES } from "./generator.mjs";
const $ = (id) => document.getElementById(id);
let serial = 0;
let templateValue = $("template").defaultValue;
let generated = false;
function invalidate() {
  generated = false;
  $("template").readOnly = false;
  if ($("template").value !== templateValue)
    $("template").value = templateValue;
  $("copy-password").disabled = true;
  $("edit-template").disabled = true;
  $("field-label").textContent = "Password template";
  $("status").textContent = "";
}
$("template").addEventListener("input", () => {
  templateValue = $("template").value;
  invalidate();
});
$("edit-template").addEventListener("click", () => {
  invalidate();
  $("template").focus();
});
$("copy-password").addEventListener("click", async () => {
  if (!generated) return;
  try {
    await navigator.clipboard.writeText($("template").value);
    $("status").textContent = "Password copied.";
  } catch {
    $("template").focus();
    $("template").select();
    $("status").textContent = "Select and copy the password manually.";
  }
});
function addRule() {
  if ($("fixed").children.length >= 10) {
    $("status").textContent = "Use up to 10 fixed-text rules.";
    return;
  }
  const row = document.createElement("div");
  row.className = "fixed-row";
  const id = ++serial;
  const text = document.createElement("input");
  text.type = "text";
  text.maxLength = 128;
  text.spellcheck = false;
  text.dataset.field = "text";
  text.id = "text-" + id;
  const mode = document.createElement("select");
  mode.dataset.field = "mode";
  mode.id = "mode-" + id;
  for (const [v, t] of [
    ["start", "At the start"],
    ["end", "At the end"],
    ["position", "At position…"],
  ]) {
    const opt = document.createElement("option");
    opt.value = v;
    opt.textContent = t;
    mode.append(opt);
  }
  const position = document.createElement("input");
  position.type = "number";
  position.min = 1;
  position.max = 128;
  position.value = 1;
  position.dataset.field = "position";
  position.id = "position-" + id;
  for (const [caption, field] of [
    ["Text", text],
    ["Placement", mode],
    ["Position (1-based)", position],
  ]) {
    const label = document.createElement("label");
    label.textContent = caption;
    label.append(field);
    row.append(label);
  }
  const update = () => {
    position.disabled = mode.value !== "position";
  };
  update();
  mode.addEventListener("change", update);
  const remove = document.createElement("button");
  remove.type = "button";
  remove.textContent = "Remove";
  remove.setAttribute("aria-label", "Remove fixed-text rule " + id);
  remove.addEventListener("click", () => {
    row.remove();
    invalidate();
  });
  row.append(remove);
  $("fixed").append(row);
}
function options() {
  const enabled = {};
  for (const key of Object.keys(CLASSES)) {
    enabled[key] = $(key).checked;
  }
  return {
    length: Number($("length").value),
    template: templateValue,
    count: 1,
    enabled,
    extra: $("extra").value,
    exclude: $("exclude").value,
    required: $("required").value,
    fixed: [...$("fixed").children].map((row) => ({
      text: row.querySelector("[data-field=text]").value,
      position:
        row.querySelector("[data-field=mode]").value === "position"
          ? Number(row.querySelector("[data-field=position]").value)
          : row.querySelector("[data-field=mode]").value,
    })),
  };
}
$("classes").addEventListener("input", invalidate);
$("classes").addEventListener("change", invalidate);
$("rules").addEventListener("input", invalidate);
$("rules").addEventListener("change", invalidate);
$("add").addEventListener("click", () => {
  invalidate();
  addRule();
});
$("rules").addEventListener("submit", (event) => {
  event.preventDefault();
  invalidate();
  try {
    const rules = options(),
      compiled = compileRules(rules),
      passwords = generatePasswords(rules);
    $("template").value = passwords[0];
    $("template").readOnly = true;
    generated = true;
    $("copy-password").disabled = false;
    $("edit-template").disabled = false;
    $("field-label").textContent = "Generated password";
    const free = compiled.fixed.filter((c) => c === null).length;
    $("status").textContent =
      `Generated ${passwords.length} locally · ${compiled.length + compiled.prefix.length + compiled.suffix.length} total characters · ${compiled.length} in generated portion · ${free} positions outside advanced fixed text.${free === 0 ? " All positions are fixed: the result contains no randomness." : ""}`;
  } catch (error) {
    $("status").textContent = error.message;
  }
});
$("clear").addEventListener("click", () => {
  $("rules").reset();
  templateValue = $("template").defaultValue;
  $("fixed").replaceChildren();
  invalidate();
});
window.addEventListener("pagehide", () => {
  invalidate();
  $("rules").reset();
  templateValue = $("template").defaultValue;
  $("fixed").replaceChildren();
});
