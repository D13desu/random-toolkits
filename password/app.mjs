import { generatePasswords, compileRules, CLASSES } from "./generator.mjs";
const $ = (id) => document.getElementById(id);
let serial = 0;
function invalidate() {
  $("passwords").replaceChildren();
  $("results").hidden = true;
  $("status").textContent = "";
  $("visible").checked = false;
}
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
  const enabled = {},
    minimum = {};
  for (const key of Object.keys(CLASSES)) {
    enabled[key] = $(key).checked;
    minimum[key] = Number($("min-" + key).value);
  }
  return {
    length: Number($("length").value),
    template: $("template").value,
    count: Number($("count").value),
    enabled,
    minimum,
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
$("rules").addEventListener("input", invalidate);
$("rules").addEventListener("change", invalidate);
for (const key of Object.keys(CLASSES))
  $(key).addEventListener("change", () => {
    $("min-" + key).value = $(key).checked ? 1 : 0;
  });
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
    for (const [i, password] of passwords.entries()) {
      const row = document.createElement("div");
      row.className = "password-row";
      const input = document.createElement("input");
      input.type = "password";
      input.readOnly = true;
      input.autocomplete = "off";
      input.spellcheck = false;
      input.value = password;
      input.setAttribute("aria-label", "Generated password " + (i + 1));
      const copy = document.createElement("button");
      copy.type = "button";
      copy.textContent = "Copy";
      copy.setAttribute("aria-label", "Copy password " + (i + 1));
      copy.addEventListener("click", async () => {
        try {
          await navigator.clipboard.writeText(input.value);
          $("status").textContent = "Password copied.";
        } catch {
          input.type = "text";
          $("visible").checked = true;
          for (const el of $("passwords").querySelectorAll("input"))
            el.type = "text";
          input.focus();
          input.select();
          $("status").textContent = "Select and copy the password manually.";
        }
      });
      row.append(input, copy);
      $("passwords").append(row);
    }
    $("results").hidden = false;
    const free = compiled.fixed.filter((c) => c === null).length;
    $("status").textContent =
      `Generated ${passwords.length} locally · ${compiled.length + compiled.prefix.length + compiled.suffix.length} total characters · ${compiled.length} in generated portion · ${free} positions outside advanced fixed text.${free === 0 ? " All positions are fixed: the result contains no randomness." : ""}`;
  } catch (error) {
    $("status").textContent = error.message;
  }
});
$("visible").addEventListener("change", () => {
  for (const input of $("passwords").querySelectorAll("input"))
    input.type = $("visible").checked ? "text" : "password";
});
$("clear").addEventListener("click", () => {
  $("rules").reset();
  $("fixed").replaceChildren();
  invalidate();
});
window.addEventListener("pagehide", () => {
  invalidate();
  $("rules").reset();
  $("fixed").replaceChildren();
});
