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

test("a designed cover can show the original and return without changing the page", () => {
  const button = Object.assign(new EventTarget(), { hidden: true, dataset: { coverOriginal: "/original", originalLabel: "Original", designedLabel: "Diseñada", unavailableLabel: "No disponible" }, setAttribute: () => {} });
  const image = Object.assign(new EventTarget(), { complete: false, hidden: false, src: "/design", dataset: { designedCover: "/design", coverFallback: "/previous" }, closest: () => ({ querySelector: () => button }) });
  image.getAttribute = () => image.src;
  const element = { querySelectorAll: () => [image], querySelector: () => null };
  const SitePage = vm.runInNewContext(script + "\nSitePage", { AbortController, window: {} });
  const page = new SitePage(element, {});
  assert.equal(button.hidden, false);
  button.dispatchEvent(new Event("click"));
  assert.equal(image.src, "/original");
  assert.equal(button.textContent, "Diseñada");
  button.dispatchEvent(new Event("click"));
  assert.equal(image.src, "/design");
  assert.equal(button.textContent, "Original");
  button.dispatchEvent(new Event("click"));
  image.dispatchEvent(new Event("error"));
  assert.equal(image.src, "/design");
  assert.equal(button.textContent, "No disponible");
  button.dispatchEvent(new Event("click"));
  assert.equal(image.src, "/design");
  image.dispatchEvent(new Event("error"));
  assert.equal(image.src, "/previous");
  assert.equal(image.hidden, false);
  image.dispatchEvent(new Event("error"));
  assert.equal(image.hidden, true);
  page.disconnect();
});


test("restoring a cached detail after showing the original starts at the persisted designed cover", () => {
  const button = Object.assign(new EventTarget(), { hidden: false, textContent: "Diseñada", dataset: { coverOriginal: "/original", originalLabel: "Original", designedLabel: "Diseñada" }, setAttribute: () => {} });
  const image = Object.assign(new EventTarget(), { complete: false, hidden: false, src: "/original", dataset: { designedCover: "/design" }, closest: () => ({ querySelector: () => button }) });
  image.getAttribute = () => image.src;
  const element = { querySelectorAll: () => [image], querySelector: () => null };
  const SitePage = vm.runInNewContext(script + "\nSitePage", { AbortController, window: {} });
  const page = new SitePage(element, {});
  assert.equal(image.src, "/design");
  assert.equal(button.textContent, "Original");
  page.disconnect();
});
