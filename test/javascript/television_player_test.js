const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/television_player.js"), "utf8");

function fixture(support = "maybe") {
  const Player = vm.runInNewContext(script + "\nTelevisionPlayer", { AbortController });
  const calls = [];
  const video = Object.assign(new EventTarget(), {
    hidden: true, src: "", canPlayType: () => support, pause: () => calls.push("pause"),
    removeAttribute: () => { video.src = ""; }, load: () => calls.push("load"),
    play: () => { calls.push("play"); return Promise.resolve(); }, focus: () => calls.push("focus"),
  });
  const player = { hidden: true };
  const status = { hidden: true, textContent: "" };
  const title = { textContent: "" };
  const stop = Object.assign(new EventTarget(), { hidden: true });
  const button = Object.assign(new EventTarget(), { dataset: { tvStream: "https://example.com/live.m3u8", tvMime: "application/vnd.apple.mpegurl", tvName: "Fixture" }, focus: () => calls.push("button") });
  const root = {
    dataset: { tvUnsupported: "Unsupported", tvError: "Unavailable" },
    querySelector(selector) { return ({ "[data-tv-video]": video, "[data-tv-player-panel]": player, "[data-tv-status]": status, "[data-tv-now]": title, "[data-tv-stop]": stop })[selector]; },
    querySelectorAll: () => [button]
  };
  const lifecycle = new Player(root);
  return { lifecycle, video, player, status, title, stop, button, calls };
}

test("only explicit channel activation sets the native source; stopping frees it", () => {
  const f = fixture();
  assert.equal(f.video.src, "");
  assert.deepEqual(f.calls, []);
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.video.src, "https://example.com/live.m3u8");
  assert.equal(f.player.hidden, false);
  assert.equal(f.title.textContent, "Fixture");
  assert.ok(f.calls.includes("play"));
  f.stop.dispatchEvent(new Event("click"));
  assert.equal(f.video.src, "");
  assert.equal(f.player.hidden, true);
  f.lifecycle.disconnect();
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.video.src, "");
});

test("native unsupported format never sets a source and explains the fallback", () => {
  const f = fixture("");
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.video.src, "");
  assert.equal(f.status.textContent, "Unsupported");
  assert.equal(f.status.hidden, false);
  assert.ok(!f.calls.includes("play"));
});

test("failed live playback releases the source and navigation suppresses stale errors", async () => {
  const f = fixture();
  let fail;
  f.video.play = () => new Promise((_, reject) => { fail = reject; });
  f.button.dispatchEvent(new Event("click"));
  fail(new Error("fixture"));
  await new Promise(setImmediate);
  assert.equal(f.video.src, "");
  assert.equal(f.status.textContent, "Unavailable");
  assert.equal(f.status.hidden, false);
  f.button.dispatchEvent(new Event("click"));
  f.lifecycle.disconnect();
  fail(new Error("late fixture"));
  await new Promise(setImmediate);
  assert.equal(f.video.src, "");
  assert.equal(f.status.hidden, true);
});
