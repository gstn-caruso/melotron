const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/site_page.js"), "utf8");

test("disconnect stops shelf and page handlers and releases its observer once", () => {
  const row = new EventTarget();
  let scrolls = 0;
  Object.assign(row, { scrollWidth: 200, clientWidth: 100, scrollLeft: 0, scrollBy: () => scrolls++ });
  const button = Object.assign(new EventTarget(), { dataset: { scroll: "1" } });
  const previousButton = Object.assign(new EventTarget(), { dataset: { scroll: "-1" } });
  const shelf = { querySelector: () => row, querySelectorAll: () => [previousButton, button] };
  const element = { querySelectorAll: (selector) => selector === "[data-shelf]" ? [shelf] : [], querySelector: () => null };
  let disconnects = 0;
  const ResizeObserver = class {
    observe() {}
    disconnect() { disconnects++; }
  };
  const SitePage = vm.runInNewContext(script + "\nSitePage", {
    AbortController, window: { ResizeObserver }, ResizeObserver, reducedMotion: true
  });
  let signal;
  const page = new SitePage(element, { music: { showPage: (_, options) => signal = options.signal } });
  button.dispatchEvent(new Event("click"));
  assert.equal(scrolls, 1);
  assert.equal(signal.aborted, false);
  page.disconnect();
  page.disconnect();
  button.dispatchEvent(new Event("click"));
  assert.equal(scrolls, 1);
  assert.equal(signal.aborted, true);
  assert.equal(disconnects, 1);
});

test("disconnect saves and frees the video and removes its end listener", () => {
  const calls = [];
  const player = Object.assign(new EventTarget(), {
    dataset: { resume: "12", playbackUrl: "metadata" },
    getAttribute: () => "original",
    pause: () => calls.push("pause")
  });
  const next = { click: () => calls.push("next") };
  const video = { querySelector: (selector) => ({ video: player, "[data-favorites-next]": next })[selector] };
  const element = { querySelectorAll: () => [], querySelector: (selector) => selector === "[data-video-view]" ? video : null };
  const SitePage = vm.runInNewContext(script + "\nSitePage", {
    AbortController, window: {},
    trackPlaybackProgress: (_, { signal }) => {
      signal.addEventListener("abort", () => calls.push("abort"));
      return { save: () => calls.push("save"), playback: { load: (_, options) => calls.push(options.position) } };
    },
    initializeVideoPlayer: () => () => calls.push("dispose")
  });
  const page = new SitePage(element, { autoplay: true });
  player.dispatchEvent(new Event("ended"));
  page.disconnect();
  page.disconnect();
  player.dispatchEvent(new Event("ended"));
  assert.deepEqual(calls, [12, "next", "save", "pause", "dispose", "abort"]);
});

test("refreshing a morphed favorites shelf detaches old arrows, observes the new row and scrolls exactly once", () => {
  const calls = [];
  const createShelf = (name) => {
    const row = Object.assign(new EventTarget(), { scrollWidth: 300, clientWidth: 100, scrollLeft: 0, scrollBy: () => calls.push(name) });
    const buttons = [-1, 1].map((scroll) => Object.assign(new EventTarget(), { dataset: { scroll: String(scroll) } }));
    return { id: "browse-favorites-test", row, buttons,
      querySelector: () => row, querySelectorAll: (selector) => selector === "[data-scroll]" ? buttons : [] };
  };
  const before = createShelf("before"), after = createShelf("after");
  const element = { querySelectorAll: (selector) => selector === "[data-shelf]" ? [before] : [], querySelector: () => null };
  const observed = new Set();
  const ResizeObserver = class { observe(row) { observed.add(row); } unobserve(row) { observed.delete(row); } disconnect() { observed.clear(); } };
  const SitePage = vm.runInNewContext(script + "\nSitePage", { AbortController, window: { ResizeObserver }, ResizeObserver, reducedMotion: true });
  const page = new SitePage(element, {});
  page.refreshShelf(after);
  before.buttons[1].dispatchEvent(new Event("click"));
  after.buttons[1].dispatchEvent(new Event("click"));
  assert.deepEqual(calls, ["after"]);
  assert.equal(observed.has(before.row), false);
  assert.equal(observed.has(after.row), true);
  page.refreshShelf(after);
  after.buttons[1].dispatchEvent(new Event("click"));
  assert.deepEqual(calls, ["after", "after"]);
  page.disconnect();
  after.buttons[1].dispatchEvent(new Event("click"));
  assert.deepEqual(calls, ["after", "after"]);
  assert.equal(observed.size, 0);
});
