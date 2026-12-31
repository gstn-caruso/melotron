const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/application.js"), "utf8");

function pageFocus({ detail = false, explicit = false, previous = false, anchor = false } = {}) {
  const calls = [];
  const control = (name) => ({
    focus: ({ preventScroll }) => calls.push([name, "focus", preventScroll]),
    scrollIntoView: () => calls.push([name, "scroll"]),
    closest: () => null,
    getClientRects: () => [{}],
    matches: () => true
  });
  const gridCard = control("grid"), play = control("play"), restored = control("restored"), fragment = control("anchor");
  const body = {};
  const document = {
    body, activeElement: body, addEventListener() {},
    querySelector(selector) {
      if (selector === "[data-remote-focus]") return explicit ? play : null;
      // The detail includes a secondary grid, but it must not match the landing-only query.
      if (selector.includes("[data-remote-grid]") &&
        (!detail || !selector.includes(":not(.catalog-detail-page)"))) return gridCard;
      return null;
    },
    getElementById(id) { return id === "previous" ? restored : id === "anchor" ? fragment : null; }
  };
  vm.runInNewContext(script + "\nrestorePageFocus()", {
    document, navigator: {}, location: { hash: anchor ? "#anchor" : "" },
    history: { state: previous ? { remoteFocus: "previous" } : {} },
    window: { matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0
  });
  return calls;
}

test("an empty album detail does not autofocus its related grid", () => {
  assert.deepEqual(pageFocus({ detail: true }), []);
});

test("the explicit play button wins over related media on a new album", () => {
  assert.deepEqual(pageFocus({ detail: true, explicit: true }), [["play", "focus", true], ["play", "scroll"]]);
});

test("landing cards and navigation restoration retain their previous behavior", () => {
  assert.deepEqual(pageFocus(), [["grid", "focus", true], ["grid", "scroll"]]);
  assert.deepEqual(pageFocus({ detail: true, explicit: true, previous: true }), [["restored", "focus", true], ["restored", "scroll"]]);
  assert.deepEqual(pageFocus({ detail: true, explicit: true, anchor: true }), [["anchor", "focus", true], ["anchor", "scroll"]]);
});

test("remote back on an independently opened album still returns to Música without a visible row", () => {
  const calls = [];
  const fallback = { click: () => calls.push("music") };
  const document = {
    addEventListener() {},
    querySelector: (selector) => selector === "a[data-remote-back-fallback][href]" ? fallback : null,
    querySelectorAll: () => []
  };
  const event = { preventDefault: () => calls.push("prevent"), repeat: false };
  const active = { closest: () => null };
  const history = { back: () => calls.push("history") };
  const navigation = { canGoBack: false };
  const context = { document, navigator: {}, history, event, active, HTMLElement: class {},
    window: { matchMedia: () => ({ matches: false }), addEventListener() {}, navigation }, progressStamps: () => () => 0 };
  vm.runInNewContext(script + "\nremoteBack(event, active)", context);
  assert.deepEqual(calls, ["prevent", "music"]);

  calls.length = 0;
  navigation.canGoBack = true;
  vm.runInContext("remoteBack(event, active)", context);
  assert.deepEqual(calls, ["prevent", "history"]);
});

test("native catalog filter submits its GET form and receives focus after navigation", () => {
  const calls = [], listeners = {};
  const filter = {
    id: "browse-sort", form: { requestSubmit: () => calls.push("submit") },
    matches: (selector) => selector === "select[data-catalog-filter]" || selector.includes("select"),
    focus: ({ preventScroll }) => calls.push(["focus", preventScroll]),
    scrollIntoView: () => calls.push("scroll"),
    closest: () => null, getClientRects: () => [{}]
  };
  const body = {};
  const document = {
    body, activeElement: body,
    addEventListener: (type, callback) => { listeners[type] = callback; },
    querySelector: () => null,
    getElementById: (id) => id === filter.id ? filter : null
  };
  const context = {
    document, navigator: {}, location: { hash: "" }, history: { state: {} },
    window: { matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0
  };
  vm.runInNewContext(script, context);
  listeners.change({ target: { matches: () => false } });
  assert.deepEqual(calls, []);
  listeners.change({ target: filter });
  vm.runInContext("restorePageFocus()", context);
  assert.deepEqual(calls, ["submit", ["focus", true], "scroll"]);
  vm.runInContext("restorePageFocus()", context);
  assert.equal(calls.length, 3);
});

test("remote Escape releases a closed native filter without stealing native picker keys", () => {
  const listeners = {}, calls = [];
  let open = false;
  const filter = { matches: selector => selector === "select[data-catalog-filter]" || (selector === "select:open" && open) };
  const card = {
    getClientRects: () => [{}], closest: () => null,
    focus: ({ preventScroll }) => calls.push(["focus", preventScroll]),
    scrollIntoView: () => calls.push("scroll")
  };
  const document = {
    activeElement: filter,
    addEventListener: (type, callback) => { listeners[type] = callback; },
    querySelector: () => null, querySelectorAll: () => [card], getElementById: () => null
  };
  vm.runInNewContext(script, {
    document, navigator: {}, history: { state: {} }, location: { hash: "" },
    window: { CSS: { supports: () => true }, matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0
  });
  const key = (key, repeat = false) => listeners.keydown({ key, repeat, preventDefault: () => calls.push("prevent") });
  open = true;
  key("Escape"); key("ArrowDown"); key("Enter");
  assert.deepEqual(calls, []);
  open = false;
  key("ArrowDown");
  assert.deepEqual(calls, []);
  key("Escape");
  assert.deepEqual(calls, ["prevent", ["focus", true], "scroll"]);
  calls.length = 0;
  key("BrowserBack", true);
  assert.deepEqual(calls, ["prevent"]);
});

test("the remote moves from a continue card to dismiss, back to its card, then to the next grid card", () => {
  const rectangle = { top: 10 };
  const dismiss = { getClientRects: () => [rectangle], matches: (selector) => selector.includes("data-continue-dismiss") };
  const following = { getBoundingClientRect: () => rectangle };
  const card = { getBoundingClientRect: () => rectangle, matches: () => false };
  const shell = { querySelector: (selector) => selector === ".media-card" ? card : dismiss };
  const grid = { querySelectorAll: () => [card, following] };
  card.closest = dismiss.closest = (selector) => selector === ".media-card-shell" ? shell : selector === "[data-remote-grid]" ? grid : null;
  const context = { document: { addEventListener() {} }, navigator: {}, window: { matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0, card, dismiss };
  vm.runInNewContext(script, context);
  assert.equal(vm.runInContext("directionalTarget(card, [1, 0])", context), dismiss);
  assert.equal(vm.runInContext("directionalTarget(dismiss, [-1, 0])", context), card);
  assert.equal(vm.runInContext("directionalTarget(dismiss, [1, 0])", context), following);
});

test("remote back from a closed episode section selector focuses its own list before related films", () => {
  const listeners = {}, calls = [];
  let open = false, controlled = true;
  const filter = {
    matches: selector => selector === "select[data-catalog-filter]" || (selector === "select:open" && open),
    getAttribute: name => name === "aria-controls" && controlled ? "episodes" : null
  };
  const card = (name, hidden = false) => ({
    getClientRects: () => hidden ? [] : [{}],
    closest: () => null,
    focus: () => calls.push(name),
    scrollIntoView: () => calls.push("scroll")
  });
  const episode = card("episode"), film = card("film");
  const document = {
    activeElement: filter,
    addEventListener: (type, callback) => { listeners[type] = callback; },
    querySelector: () => null,
    querySelectorAll: () => [film],
    getElementById: id => id === "episodes" ? { querySelectorAll: () => [card("hidden", true), episode] } : null
  };
  vm.runInNewContext(script, {
    document, navigator: {}, history: { state: {} }, location: { hash: "" },
    window: { CSS: { supports: () => true }, matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0
  });
  const key = key => listeners.keydown({ key, preventDefault: () => calls.push("prevent") });
  open = true;
  key("Escape"); key("ArrowDown");
  assert.deepEqual(calls, []);
  open = false;
  key("Escape");
  assert.deepEqual(calls, ["prevent", "episode", "scroll"]);
  calls.length = 0;
  key("BrowserBack");
  assert.deepEqual(calls, ["prevent", "episode", "scroll"]);
  controlled = false;
  calls.length = 0;
  key("Escape");
  assert.deepEqual(calls, ["prevent", "film", "scroll"]);
});

test("a saga episode keeps details, direct play and favorite reachable by remote", () => {
  const row = {};
  const control = () => ({ getClientRects: () => [{}], closest: selector => selector === ".episode-row" ? row : null });
  const card = control(), play = control(), favorite = control();
  row.querySelector = selector => ({ ".episode-card": card, ".episode-play": play, ".favorite-button": favorite }[selector]);
  const context = { document: { addEventListener() {} }, navigator: {}, window: { matchMedia: () => ({ matches: false }), addEventListener() {} },
    getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0, card, play, favorite };
  vm.runInNewContext(script, context);
  assert.equal(vm.runInContext("directionalTarget(card,[1,0])", context), play);
  assert.equal(vm.runInContext("directionalTarget(play,[1,0])", context), favorite);
  assert.equal(vm.runInContext("directionalTarget(favorite,[-1,0])", context), play);
  assert.equal(vm.runInContext("directionalTarget(play,[-1,0])", context), card);
});

test("explicit contextual Back wins over history and retains its actual href on click", () => {
  const calls = [], listeners = {};
  const link = {
    origin: "http://localhost", id: "", target: "",
    matches: selector => selector === "[data-remote-return]" || selector === "[data-remote-return-exact]",
    closest: () => null, getClientRects: () => [{}],
    hasAttribute: () => false, click: () => calls.push("destination")
  };
  class Element {
    closest() { return link; }
  }
  const document = {
    addEventListener: (type, callback) => { listeners[type] = callback; },
    querySelector: () => null, querySelectorAll: selector => selector.includes("remote-return-exact") ? [link] : []
  };
  const event = { preventDefault: () => calls.push("prevent"), repeat: false };
  const active = { closest: () => null };
  const history = { state: { remoteReturnToCard: true }, back: () => calls.push("history") };
  const context = { document, navigator: {}, history, event, active, HTMLElement: class {}, Element,
    location: { origin: link.origin }, getComputedStyle: () => ({ visibility: "visible" }),
    window: { matchMedia: () => ({ matches: false }), addEventListener() {}, navigation: { canGoBack: true } },
    progressStamps: () => () => 0 };
  vm.runInNewContext(script + "\nremoteBack(event, active)", context);
  assert.deepEqual(calls, ["prevent", "destination"]);
  calls.length = 0;
  // The click handler must also leave the exact contextual href to Turbo.
  listeners.click({ button: 0, target: new Element(), preventDefault: () => calls.push("prevent") });
  assert.deepEqual(calls, []);
});

test("a hidden exact movie return takes priority over browser history without a focusable row", () => {
  const calls = [];
  const link = { closest: () => ({}), click: () => calls.push("saga") };
  const document = {
    addEventListener() {},
    querySelector: selector => selector === "a[data-remote-return-exact][data-remote-back-fallback][hidden][href]" ? link : null,
    querySelectorAll: selector => selector.includes("remote-return-exact") ? [link] : []
  };
  const event = { preventDefault: () => calls.push("prevent"), repeat: false };
  const active = { closest: () => null };
  vm.runInNewContext(script + "\nremoteBack(event, active)", {
    document, navigator: {}, event, active, HTMLElement: class {},
    history: { back: () => calls.push("history") },
    window: { matchMedia: () => ({ matches: false }), addEventListener() {}, navigation: { canGoBack: true } },
    progressStamps: () => () => 0
  });
  assert.deepEqual(calls, ["prevent", "saga"]);
});


test("explicit native TV selection never submits on change, Escape reaches confirmation and OK submits once", () => {
  const calls = [], listeners = {};
  let open = false;
  const submit = {
    matches: selector => selector === "a[href], button:not(:disabled), summary",
    getClientRects: () => [{}], closest: () => null,
    focus: () => { document.activeElement = submit; calls.push("focus submit"); },
    scrollIntoView: () => calls.push("scroll"), click: () => picker.form.requestSubmit()
  };
  const picker = {
    id: "tv-country", form: { requestSubmit: () => calls.push("submit"), querySelector: () => submit },
    matches: selector => selector === "select[data-remote-picker]" || (selector === "select:open" && open)
  };
  const document = { activeElement: picker, addEventListener: (type, callback) => { listeners[type] = callback; }, querySelector: () => null, querySelectorAll: () => [], getElementById: () => null };
  vm.runInNewContext(script, { document, navigator: {}, history: { state: {} }, location: { hash: "" }, window: { CSS: { supports: () => true }, matchMedia: () => ({ matches: false }), addEventListener() {} }, getComputedStyle: () => ({ visibility: "visible" }), progressStamps: () => () => 0 });
  listeners.change({ target: picker });
  const key = (key, repeat = false) => listeners.keydown({ key, repeat, preventDefault: () => calls.push("prevent") });
  open = true; key("Escape"); key("ArrowDown"); key("Enter");
  assert.deepEqual(calls, []);
  open = false; key("ArrowDown"); key("Escape");
  assert.deepEqual(calls, ["prevent", "focus submit", "scroll"]);
  assert.equal(document.activeElement, submit);
  key("OK");
  assert.deepEqual(calls, ["prevent", "focus submit", "scroll", "prevent", "submit"]);
  key("Select", true);
  assert.deepEqual(calls, ["prevent", "focus submit", "scroll", "prevent", "submit", "prevent"]);
});
