const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/adapted_playback.js"), "utf8");
const tick = () => new Promise((resolve) => setImmediate(resolve));

function fixture({ blocked = false, deferredPlay = false } = {}) {
  const requests = [], sources = [], states = [], playAttempts = [];
  let source = "", allow = !blocked;
  const player = Object.assign(new EventTarget(), {
    tagName: "AUDIO", paused: true, ended: false, readyState: 0, duration: NaN, currentTime: 0,
    volume: 1, muted: false, currentSrc: "", buffered: { length: 0 },
    getAttribute(key) { return key === "src" ? source : null; },
    removeAttribute() { source = ""; },
    load() { this.currentSrc = ""; this.readyState = 0; this.currentTime = 0; this.dispatchEvent(new Event("emptied")); },
    pause() { this.paused = true; this.dispatchEvent(new Event("pause")); },
    play() { if (deferredPlay) return new Promise((resolve, reject) => playAttempts.push({ resolve, reject })); if (!allow) return Promise.reject(new DOMException("Blocked", "NotAllowedError")); this.paused = false; return Promise.resolve(); },
    canPlayType(type) { return type.startsWith("audio/") ? "probably" : ""; }
  });
  Object.defineProperty(player, "src", { get: () => source, set(value) { source = value; player.currentSrc = value; sources.push(value); } });
  const loading = { hidden: true, textContent: "Loading audio", dataset: { blockedLabel: "Press play to continue" } };
  class FakeMediaSource extends EventTarget { static isTypeSupported() { return true; } }
  const ctx = { player, loading, window: { MediaSource: FakeMediaSource }, location: { href: "http://melotron.test/" },
    URL: class extends URL { static createObjectURL() { return "blob:http://melotron.test/adapted"; } static revokeObjectURL() {} },
    AbortController, Event, CustomEvent, DOMException, clearTimeout, setTimeout,
    fetch(url, options) { return new Promise((resolve) => requests.push({ url, options, resolve })); },
    onStateChange: () => states.push([player.paused, loading.hidden]) };
  const playback = vm.runInNewContext(script + "\ncreateMediaPlayback(player, { loading, onStateChange })", ctx);
  const finishMetadata = (index = 0) => requests[index].resolve({ ok: true, json: async () => ({ duration: 100, variants: [
    { url: "/titulo/1/stream", direct: true, type: "audio/flac" }, { url: "/titulo/1/compatible/aac", direct: false, type: "audio/mp4" }
  ] }) });
  const load = (type = "audio/flac", originalUrl = "/titulo/1/stream") => playback.load("/titulo/1/reproduccion", { originalUrl, directType: type, autoplay: true });
  return { playback, player, loading, requests, sources, states, playAttempts, load, finishMetadata, allow: () => allow = true };
}

test("verified direct audio starts immediately while the metadata request runs in parallel exactly once", async () => {
  const f = fixture(); f.load();
  assert.equal(f.player.src, "http://melotron.test/titulo/1/stream");
  assert.equal(f.requests.length, 1);
  assert.equal(f.playback.requested(), true);
  assert.equal(f.loading.hidden, false);
  f.player.readyState = 4; f.player.dispatchEvent(new Event("playing"));
  assert.equal(f.loading.hidden, true);
  f.finishMetadata(); await tick();
  assert.deepEqual(f.sources, ["http://melotron.test/titulo/1/stream"]);
});

test("pause and STOP cancel pending playback and stale metadata cannot restart or replace audio", async () => {
  const f = fixture(); f.load("audio/mp4");
  assert.equal(f.sources.length, 0);
  assert.equal(f.playback.requested(), true);
  assert.equal(f.loading.hidden, false);
  f.playback.pause(); assert.equal(f.playback.requested(), false); assert.equal(f.loading.hidden, true);
  f.finishMetadata(); await tick(); assert.equal(f.player.paused, true);
  f.load("audio/mp4"); f.playback.stop();
  assert.equal(f.requests[1].options.signal.aborted, true);
  assert.equal(f.loading.hidden, true);
  f.finishMetadata(1); await tick();
  assert.equal(f.player.src, ""); assert.equal(f.playback.requested(), false);
});

test("a failed optimistic direct source waits for metadata and falls back without retrying the original", async () => {
  const f = fixture(); f.load();
  f.player.dispatchEvent(new Event("error"));
  assert.equal(f.player.src, "");
  assert.equal(f.loading.hidden, false);
  f.finishMetadata(); await tick();
  assert.deepEqual(f.sources, ["http://melotron.test/titulo/1/stream", "blob:http://melotron.test/adapted"]);
});

test("browser autoplay denial leaves the track paused with a clear resume action; external URLs never fast-path", async () => {
  const f = fixture({ blocked: true }); f.load(); await tick();
  assert.equal(f.playback.requested(), false);
  assert.equal(f.player.paused, true);
  assert.equal(f.loading.textContent, "Press play to continue");
  f.allow(); f.player.readyState = 4; f.playback.play(); f.player.dispatchEvent(new Event("playing"));
  assert.equal(f.loading.hidden, true);
  const other = fixture(); other.load("audio/flac", "https://other.invalid/stream");
  assert.deepEqual(other.sources, []);
  const mismatch = fixture(); mismatch.load("audio/flac", "/titulo/2/stream");
  assert.deepEqual(mismatch.sources, []);
  const credentials = fixture(); credentials.load("audio/flac", "http://user:secret@melotron.test/titulo/1/stream");
  assert.deepEqual(credentials.sources, []);
});

test("late metadata and rejected play from a previous selection cannot revive STOP or change the next source", async () => {
  const f = fixture({ deferredPlay: true });
  f.load(); f.playback.stop();
  f.playAttempts[0].reject(new DOMException("Late denial", "NotAllowedError"));
  f.finishMetadata(); await tick();
  assert.equal(f.player.src, ""); assert.equal(f.loading.hidden, true); assert.equal(f.playback.requested(), false);
  f.load();
  f.playback.load("/titulo/2/reproduccion", { originalUrl: "/titulo/2/stream", directType: "audio/flac", autoplay: true });
  f.playAttempts[1].reject(new DOMException("Late denial", "NotAllowedError"));
  f.finishMetadata(1); await tick();
  assert.equal(f.player.src, "http://melotron.test/titulo/2/stream");
  assert.equal(f.playback.requested(), true);
  assert.equal(f.loading.textContent, "Loading audio");
});
