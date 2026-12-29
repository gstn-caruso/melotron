const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/discussion_rating.js"), "utf8");

function ratingField(savedRating = "") {
  const listeners = {};
  const clear = { value: "" }, status = { textContent: "", dataset: { clearMessage: "Cleared" } };
  const attributes = new Set();
  const fieldset = { querySelector: selector => selector === "[data-discussion-rating-clear]" ? clear : status };
  const group = {
    dataset: { savedRating },
    querySelectorAll: () => options,
    closest: () => fieldset,
    setPointerCapture() {},
    toggleAttribute: (name, value) => value ? attributes.add(name) : attributes.delete(name),
    removeAttribute: name => attributes.delete(name)
  };
  const options = Array.from({ length: 5 }, (_, index) => ({
    value: String(index + 1), checked: false,
    getBoundingClientRect: () => ({ left: 44 * index, width: 44 }),
    closest: () => group,
    focus() {}
  }));
  const context = {
    document: { addEventListener: (name, fn) => { listeners[name] = fn; } },
    queueMicrotask, group, options
  };
  vm.runInNewContext(script, context);
  return {
    selected: () => options.find(option => option.checked)?.value,
    clear: () => clear.value,
    markedCleared: () => attributes.has("data-rating-cleared"),
    status: () => status.textContent,
    toggle: value => vm.runInContext(`toggleDiscussionRating(options[${value - 1}])`, context),
    pointer: (type, value) => listeners[type]({
      target: options[value - 1], clientX: 44 * (value - 1) + 22,
      pointerId: 1, isPrimary: true, button: 0, type, preventDefault() {}
    })
  };
}

test("the existing whole rating is unchanged until the same star is explicitly toggled off", () => {
  const field = ratingField("4");
  assert.equal(field.selected(), undefined);
  assert.equal(field.clear(), "");
  field.toggle(4);
  assert.equal(field.selected(), undefined);
  assert.equal(field.clear(), "remove");
  assert.equal(field.markedCleared(), true);
  assert.equal(field.status(), "Cleared");
  field.toggle(2);
  assert.equal(field.selected(), "2");
  assert.equal(field.clear(), "");
  assert.equal(field.markedCleared(), false);
});

test("historical fractions are preserved until a whole rating is selected and toggled", () => {
  const field = ratingField("3.5");
  assert.equal(field.clear(), "");
  field.toggle(3);
  assert.equal(field.selected(), "3");
  assert.equal(field.clear(), "");
  field.toggle(3);
  assert.equal(field.selected(), undefined);
  assert.equal(field.clear(), "remove");
});

test("dragging across stars selects the last position without clearing on release", () => {
  const field = ratingField();
  field.pointer("pointerdown", 2);
  field.pointer("pointermove", 4);
  field.pointer("pointerup", 4);
  assert.equal(field.selected(), "4");
  field.pointer("pointerdown", 4);
  field.pointer("pointerup", 4);
  assert.equal(field.selected(), undefined);
  assert.equal(field.clear(), "");
});

test("canceling a touch drag restores the original draft or unchanged saved rating", () => {
  const field = ratingField("4");
  field.pointer("pointerdown", 2);
  field.pointer("pointermove", 3);
  field.pointer("pointercancel", 3);
  assert.equal(field.selected(), undefined);
  assert.equal(field.clear(), "");
  assert.equal(field.markedCleared(), false);
  field.toggle(2);
  field.pointer("pointerdown", 2);
  field.pointer("pointermove", 5);
  field.pointer("pointercancel", 5);
  assert.equal(field.selected(), "2");
  assert.equal(field.clear(), "");
});
