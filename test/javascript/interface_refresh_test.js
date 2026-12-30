const { test } = require("node:test");
const assert = require("node:assert/strict");
const vm = require("node:vm");
const fs = require("node:fs");
const path = require("node:path");
const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/application.js"), "utf8");

function fixture({ markedArrival = false, referrer = "http://melotron.test/titulo/7?reproducir=1", type = "navigate", legacyType } = {}) {
  const listeners = new Map(), calls = [];
  const location = new URL("http://melotron.test/titulo/7?reproducir=1");
  const page = { dataset: { accentStyle: "" } }, session = {};
  const document = {
    body: { dataset: { profileId: "1" } }, documentElement: { style: {} }, referrer,
    addEventListener(event, handler) { if (!listeners.has(event)) listeners.set(event, []); listeners.get(event).push(handler); },
    querySelector(selector) { return selector === "[data-site-page]" ? page : selector === "[data-music-session]" ? session : null; },
    getElementById() { return null; }
  };
  const window = { addEventListener() {}, performance: { getEntriesByType: () => type === null ? [] : [{ type }], navigation: { type: legacyType } },
    Turbo: { cache: { clear() {} }, visit(url, { action }) { calls.push(["visit", url, action]); } } };
  vm.runInNewContext(script, { window, document, navigator: {}, location, URL, Element: class {}, history: { state: {} },
    progressStamps: () => () => 0,
    initializeAlbumPlayer(_, options) {
      calls.push(["arrival", options.reload, options.sameDestinationNavigation]);
      return { arrivedFromInterfaceRefresh: markedArrival && options.sameDestinationNavigation, willReloadInterface() { calls.push(["mark"]); } };
    },
    SitePage: class { constructor(_, { autoplay }) { calls.push(["autoplay", autoplay]); } }
  });
  const fire = (name, event = {}) => { for (const fn of listeners.get(name) || []) fn(event); };
  fire("DOMContentLoaded");
  const refresh = () => fire("click", { button: 0, target: { closest: (selector) => selector === "[data-refresh-interface]" ? {} : null }, preventDefault() {}, stopImmediatePropagation() {} });
  return { fire, refresh, calls, location };
}

test("only the explicit interface-refresh request can mark a tracked asset invalidation", () => {
  const f = fixture();
  const reload = () => f.fire("turbo:reload", { detail: { reason: "tracked_element_mismatch" } });
  reload();
  assert.equal(f.calls.filter(([name]) => name === "mark").length, 0);
  f.refresh();
  f.fire("turbo:visit", { detail: { url: f.location.href, action: "replace" } });
  f.fire("turbo:before-fetch-response", { detail: { fetchResponse: { location: f.location } } });
  f.fire("turbo:reload", { detail: { reason: "turbo_visit_control_is_reload" } });
  assert.equal(f.calls.filter(([name]) => name === "mark").length, 0);
  reload();
  assert.equal(f.calls.filter(([name]) => name === "mark").length, 1);
  f.refresh();
  f.fire("turbo:visit", { detail: { url: "http://melotron.test/inicio", action: "advance" } });
  reload();
  assert.equal(f.calls.filter(([name]) => name === "mark").length, 1);
  f.refresh();
  f.fire("turbo:before-fetch-response", { detail: { fetchResponse: { location: new URL("http://melotron.test/titulo/7") } } });
  reload();
  assert.equal(f.calls.filter(([name]) => name === "mark").length, 1);
});

test("marked arrival suppresses route autoplay; ordinary navigation and differing query do not restore", () => {
  const f = fixture({ markedArrival: true });
  assert.deepEqual(f.calls, [["arrival", false, true], ["autoplay", false]]);
  const ordinary = fixture();
  assert.deepEqual(ordinary.calls, [["arrival", false, true], ["autoplay", true]]);
  const different = fixture({ markedArrival: true, referrer: "http://melotron.test/titulo/7" });
  assert.deepEqual(different.calls, [["arrival", false, false], ["autoplay", true]]);
  const external = fixture({ markedArrival: true, referrer: "http://other.test/titulo/7?reproducir=1" });
  assert.deepEqual(external.calls, [["arrival", false, false], ["autoplay", true]]);
});


test("older WebKit Navigation Timing reload preserves reload-only behavior", () => {
  const oldWebKit = fixture({ type: null, legacyType: 1 });
  assert.deepEqual(oldWebKit.calls, [["arrival", true, false], ["autoplay", false]]);
});
