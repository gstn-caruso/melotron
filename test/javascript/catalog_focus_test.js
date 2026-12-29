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
  const shelfCard = control("shelf"), play = control("play"), restored = control("restored"), fragment = control("anchor");
  const body = {};
  const document = {
    body, activeElement: body, addEventListener() {},
    querySelector(selector) {
      if (selector === "[data-remote-focus]") return explicit ? play : null;
      // The detail includes a secondary shelf, but it must not match the landing-only query.
      if (selector.includes("[data-shelf]") &&
        (!detail || !selector.includes(":not(.catalog-detail-page)"))) return shelfCard;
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

test("an empty album detail does not autofocus its related shelf", () => {
  assert.deepEqual(pageFocus({ detail: true }), []);
});

test("the explicit play button wins over related media on a new album", () => {
  assert.deepEqual(pageFocus({ detail: true, explicit: true }), [["play", "focus", true], ["play", "scroll"]]);
});

test("landing cards and navigation restoration retain their previous behavior", () => {
  assert.deepEqual(pageFocus(), [["shelf", "focus", true], ["shelf", "scroll"]]);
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
