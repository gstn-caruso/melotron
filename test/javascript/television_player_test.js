const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/television_player.js"), "utf8");

function fixture(support = "maybe") {
  const Player = vm.runInNewContext(script + "\nTelevisionPlayer", { AbortController });
  const calls = [];
  const page = new EventTarget();
  const video = Object.assign(new EventTarget(), {
    hidden: true, src: "", canPlayType: () => support, pause: () => calls.push("pause"),
    removeAttribute: () => { video.src = ""; }, load: () => calls.push("load"),
    play: () => { calls.push("play"); return Promise.resolve(); }, focus: () => calls.push("focus"),
  });
  const player = { hidden: true };
  const status = { hidden: true, textContent: "" };
  const title = { textContent: "" };
  const stop = Object.assign(new EventTarget(), { hidden: true, focus: () => calls.push("stop focus") });
  const button = Object.assign(new EventTarget(), { dataset: { tvStream: "https://example.com/live.m3u8", tvMime: "application/vnd.apple.mpegurl", tvName: "Fixture" }, focus: () => calls.push("button") });
  const frames = [];
  const embedSlot = { hidden: true, append: (frame) => frames.push(frame) };
  const root = {
    ownerDocument: { defaultView: page, createElement: (tag) => {
      assert.equal(tag, "iframe");
      return { attrs: {}, setAttribute(key, value) { this.attrs[key] = value; }, focus() {}, remove() { this.removed = true; } };
    } },
    dataset: { tvUnsupported: "Unsupported", tvError: "Unavailable" },
    querySelector(selector) { return ({ "[data-tv-video]": video, "[data-tv-player-panel]": player, "[data-tv-status]": status, "[data-tv-now]": title, "[data-tv-stop]": stop, "[data-tv-embed-slot]": embedSlot })[selector]; },
    querySelectorAll: () => [button]
  };
  const lifecycle = new Player(root);
  return { page, lifecycle, video, player, status, title, stop, button, calls, frames, embedSlot };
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
  assert.ok(f.calls.includes("stop focus"));
  assert.ok(!f.calls.includes("focus"));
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

test("authorized embed is created only on explicit click, sandboxed and removed on switching or exit", () => {
  const f = fixture();
  delete f.button.dataset.tvStream;
  delete f.button.dataset.tvMime;
  f.button.dataset.tvEmbed = "gCNeDWCI0vo";
  assert.equal(f.frames.length, 0);
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.video.src, "");
  assert.equal(f.frames.length, 1);
  const frame = f.frames[0];
  assert.equal(frame.src, "https://www.youtube.com/embed/gCNeDWCI0vo?autoplay=1&playsinline=1");
  assert.equal(frame.attrs.sandbox, "allow-scripts allow-same-origin allow-presentation");
  assert.equal(frame.attrs.referrerpolicy, "strict-origin-when-cross-origin");
  assert.ok(!frame.attrs.sandbox.includes("allow-top-navigation"));
  assert.equal(f.embedSlot.hidden, false);
  f.button.dataset.tvEmbed = "hw4uHyct4vg";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(frame.removed, true);
  assert.equal(f.frames.length, 2);
  f.lifecycle.disconnect();
  assert.equal(f.frames[1].removed, true);
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 2);
});

test("malformed embed identifier cannot create an iframe", () => {
  const f = fixture();
  f.button.dataset.tvEmbed = "https://untrusted.example/embed/abc";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 0);
  assert.equal(f.video.src, "");
  assert.equal(f.status.textContent, "Unavailable");
});

test("explicit official TV Câmara provider loads only its documented fixed embed", () => {
  const f = fixture();
  f.button.dataset.tvProvider = "camara";
  f.button.dataset.tvEmbed = "camara";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 1);
  assert.equal(f.frames[0].src, "https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html");
  f.button.dataset.tvEmbed = "https://evil.example/embed";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames[0].removed, true);
  assert.equal(f.frames.length, 1);
});

test("TV Brasil direct official embed uses only the published fixed path", () => {
  const f = fixture();
  f.button.dataset.tvProvider = "tvbrasil";
  f.button.dataset.tvEmbed = "tvbrasil";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 1);
  assert.equal(f.frames[0].src, "https://aovivo.ebc.com.br/embed-tvbrasil.html");
  f.button.dataset.tvProvider = "camara";
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 1);
  assert.equal(f.frames[0].removed, true);
});


test("pagehide clears native and embedded media even with BFCache without discarding click listeners", () => {
  const f = fixture();
  const hide = () => f.page.dispatchEvent(Object.assign(new Event("pagehide"), { persisted: true }));
  f.button.dispatchEvent(new Event("click"));
  assert.notEqual(f.video.src, "");
  hide();
  assert.equal(f.video.src, "");
  assert.equal(f.player.hidden, true);
  f.page.dispatchEvent(Object.assign(new Event("pageshow"), { persisted: true }));
  assert.equal(f.video.src, "");
  f.button.dataset.tvEmbed = "hw4uHyct4vg";
  f.button.dispatchEvent(new Event("click"));
  hide();
  assert.equal(f.frames[0].removed, true);
  f.page.dispatchEvent(Object.assign(new Event("pageshow"), { persisted: true }));
  assert.equal(f.frames.length, 1);
  f.button.dispatchEvent(new Event("click"));
  assert.equal(f.frames.length, 2);
  f.lifecycle.disconnect();
  assert.equal(f.frames[1].removed, true);
});
