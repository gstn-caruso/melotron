const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/site_page.js"), "utf8");

test("disconnect stops image and page handlers", () => {
  const image = Object.assign(new EventTarget(), { complete: false, hidden: false });
  const element = { querySelectorAll: (selector) => selector === "[data-hide-on-error]" ? [image] : [], querySelector: () => null };
  const SitePage = vm.runInNewContext(script + "\nSitePage", { AbortController, window: {} });
  let signal;
  const page = new SitePage(element, { music: { showPage: (_, options) => signal = options.signal } });
  image.dispatchEvent(new Event("error"));
  assert.equal(image.hidden, true);
  image.hidden = false;
  page.disconnect();
  page.disconnect();
  image.dispatchEvent(new Event("error"));
  assert.equal(image.hidden, false);
  assert.equal(signal.aborted, true);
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
