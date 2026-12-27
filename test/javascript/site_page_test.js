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
