const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const js = name => fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts", name), "utf8");

function fire(target, type, fields = {}) {
  target.dispatchEvent(Object.assign(new Event(type), fields));
}

function timelineFixture() {
  const control = () => Object.assign(new EventTarget(), {
    dataset: {}, style: { setProperty() {} }, querySelector: () => control(),
    setAttribute() {}, get valueAsNumber() { return Number(this.value); }
  });
  const timeline = control();
  // EventTarget's Object.assign copies accessor values. Native inputs read
  // valueAsNumber from their current value.
  Object.defineProperty(timeline, "valueAsNumber", { get: () => Number(timeline.value) });
  const elapsed = control(), total = control(), toggle = control(), fullscreen = control();
  const controls = {
    "[data-video-toggle]": toggle, "[data-video-fullscreen]": fullscreen,
    "[data-video-timeline]": timeline, "[data-video-elapsed]": elapsed, "[data-video-duration]": total
  };
  const view = Object.assign(new EventTarget(), {
    dataset: {}, classList: { add() {}, remove() {}, contains: () => false },
    querySelector: key => controls[key] || null, querySelectorAll: () => []
  });
  const player = Object.assign(new EventTarget(), {
    paused: true, duration: 100, currentTime: 10, buffered: { length: 0 },
    textTracks: new EventTarget(), querySelectorAll: () => [], playbackRate: 1
  });
  let state = { position: 10, duration: 100 };
  let saves = 0;
  const seeks = [];
  const progress = {
    playback: {
      timeline: () => state,
      seek(position) { seeks.push(position); state = { position, duration: 100 }; return true; },
      pause() {}, play() {}
    },
    save() { saves++; }
  };
  const document = new EventTarget();
  const context = { view, player, progress, document, window: {
    matchMedia: () => ({ matches: false }), setTimeout: () => 1, clearTimeout() {}
  }, playbackTime: String, remoteBackKeys: [], AbortController };
  vm.runInNewContext(js("video_player.js") + "\ninitializeVideoPlayer(view, player, progress, new AbortController().signal)", context);
  const pointer = { isPrimary: true, button: 0, pointerId: 7 };
  return {
    timeline, player, elapsed, total, seeks,
    start() { fire(timeline, "pointerdown", pointer); },
    input(value) { timeline.value = value; fire(timeline, "input"); },
    movePlayback(position) { state = { position, duration: 100 }; fire(player, "timeupdate"); },
    release() { fire(document, "pointerup", pointer); },
    cancel() { fire(document, "pointercancel", pointer); },
    settle(completed) { fire(player, "playback-seek-finished", { detail: { completed } }); },
    saves: () => saves
  };
}

test("scrubbing previews the thumb and time despite playback events, then seeks once on release", () => {
  const fixture = timelineFixture();
  fixture.start();
  fixture.input(35);
  fixture.movePlayback(11);
  assert.equal(fixture.timeline.value, 35);
  assert.equal(fixture.elapsed.textContent, "35");
  fixture.input(80);
  assert.deepEqual(fixture.seeks, []);
  fixture.release();
  assert.deepEqual(fixture.seeks, [80]);
  assert.equal(fixture.timeline.value, 80);
  fixture.player.duration = NaN;
  fixture.player.currentTime = 0;
  fire(fixture.player, "emptied");
  assert.equal(fixture.timeline.value, 80);
  assert.equal(fixture.total.textContent, "100");
  assert.equal(fixture.timeline.disabled, false);
  assert.equal(fixture.saves(), 0);
  fixture.settle(true);
  assert.equal(fixture.saves(), 1);
});

test("cancelled pointer gesture restores real playhead, keyboard input seeks immediately and failed seek is not saved", () => {
  const fixture = timelineFixture();
  fixture.start();
  fixture.input(77);
  fixture.movePlayback(12);
  fixture.cancel();
  assert.equal(fixture.timeline.value, 12);
  assert.deepEqual(fixture.seeks, []);
  fixture.input(13);
  assert.deepEqual(fixture.seeks, [13]);
  fixture.settle(false);
  assert.equal(fixture.saves(), 0);
});

async function adaptedFixture(direct = false, frameAware = false, canvasOptions = {}) {
  const player = Object.assign(new EventTarget(), {
    paused: false, currentTime: 0, duration: NaN, readyState: 0, seeking: false,
    volume: 1, muted: false, buffered: { length: 0 }, src: "", currentSrc: "",
    getAttribute(key) { return key === "src" ? this.src : null; },
    removeAttribute() { this.src = ""; },
    load() { this.currentSrc = ""; this.duration = NaN; this.currentTime = 0; this.readyState = 0; fire(this, "emptied"); },
    pause() { this.paused = true; fire(this, "pause"); },
    play() { this.paused = false; return Promise.resolve(); },
    canPlayType() { return "probably"; }
  });
  const attributes = new Set(), frames = new Map(), timers = new Map(), draws = [];
  const seekFrame = { hidden: true, width: 0, height: 0,
    getContext() {
      if (canvasOptions.unsupported) return null;
      return { drawImage(media, _, __, width, height) {
        if (canvasOptions.failure) throw new Error("Canvas unavailable");
        draws.push({ position: media.currentTime, width, height });
      } };
    }
  };
  let frameCounter = 0, timerCounter = 0;
  const loading = { hidden: true, textContent: "Adapting", dataset: { seekLabel: "Seeking" } };
  if (frameAware) Object.assign(player, {
    tagName: "VIDEO", videoWidth: 3840, videoHeight: 2160,
    toggleAttribute: (key, value) => value ? attributes.add(key) : attributes.delete(key),
    requestVideoFrameCallback(callback) { const id = ++frameCounter; frames.set(id, callback); return id; },
    cancelVideoFrameCallback(id) { frames.delete(id); }
  });
  const sources = [];
  class FakeMediaSource extends EventTarget { static isTypeSupported() { return true; } }
  const mediaSources = [];
  let counter = 0;
  const variant = { url: "/stream", type: "video/mp4", direct };
  const context = {
    player, loading, seekFrame, window: { MediaSource: FakeMediaSource },
    URL: class extends URL {
      static createObjectURL(source) { mediaSources.push(source); return "blob:http://localhost/" + ++counter; }
      static revokeObjectURL() {}
    }, location: { href: "http://localhost" }, Event, CustomEvent, AbortController,
    fetch: async () => ({ ok: true, json: async () => ({ duration: 100, variants: [variant] }) }), sources,
    setTimeout(callback) { const id = ++timerCounter; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); }
  };
  const playback = vm.runInNewContext(js("adapted_playback.js") + `
    appendAdaptedMedia = async (_, source) => sources.push(source);
    createMediaPlayback(player, { loading, seekFrame })
  `, context);
  playback.load("/metadata", { autoplay: true });
  await new Promise(resolve => setImmediate(resolve));
  function start(position) {
    player.currentSrc = player.src;
    player.duration = 100;
    player.currentTime = position;
    player.readyState = 2;
    player.buffered = { length: 1, start: () => position, end: () => position + 15 };
    if (!direct) {
      const mediaSource = mediaSources.at(-1);
      fire(mediaSource, "sourceopen");
      const source = sources.at(-1);
      source.startedAt = position;
      source.awaitingStart = false;
    } else fire(player, "loadedmetadata");
    fire(player, "loadeddata");
    fire(player, "seeked");
  }
  start(0);
  return { player, playback, sources, mediaSources, start, loading, seekFrame, draws,
    masked: () => attributes.has("data-video-seeking"),
    pendingFrame: () => frames.values().next().value,
    frame(mediaTime) { const callbacks = [...frames.values()]; frames.clear(); callbacks.forEach(callback => callback(0, { mediaTime })); },
    expireFrames() { const callbacks = [...timers.values()]; timers.clear(); callbacks.forEach(callback => callback()); }
  };
}

test("out-of-buffer adapted seek keeps target during source replacement, ignores stale readiness and settles on real data", async () => {
  const { playback, player, sources, mediaSources, start } = await adaptedFixture();
  assert.equal(mediaSources.length, 1);
  assert.equal(playback.seek(60), true);
  assert.equal(mediaSources.length, 2);
  assert.equal(sources[0].controller.signal.aborted, true);
  assert.equal(playback.seeking(), true);
  assert.equal(playback.timeline().position, 60);
  assert.equal(playback.timeline().duration, 100);
  fire(player, "seeked");
  assert.equal(playback.seeking(), true);
  // A new user seek supersedes the in-flight adaptation.
  assert.equal(playback.seek(80), true);
  assert.equal(mediaSources.length, 3);
  assert.equal(playback.timeline().position, 80);
  start(80);
  assert.equal(playback.seeking(), false);
  assert.equal(playback.timeline().position, 80);
  assert.equal(player.paused, false);
});

test("direct and buffered adapted seeks reuse the existing source and wait for seek completion", async () => {
  for (const direct of [true, false]) {
    const { playback, player, mediaSources } = await adaptedFixture(direct);
    const before = player.src;
    const originalCount = mediaSources.length;
    assert.equal(playback.seek(10), true);
    assert.equal(player.src, before);
    assert.equal(mediaSources.length, originalCount);
    assert.equal(playback.seeking(), true);
    player.seeking = true;
    fire(player, "timeupdate");
    assert.equal(playback.seeking(), true);
    player.seeking = false;
    fire(player, "seeked");
    assert.equal(playback.seeking(), false);
    assert.equal(playback.timeline().position, 10);
  }
});

test("video seek masks old frames, ignores superseded callbacks and only shows the new frame", async () => {
  const fixture = await adaptedFixture(true, true);
  const { playback, player, loading } = fixture;
  playback.seek(40);
  assert.equal(fixture.masked(), true);
  assert.equal(loading.hidden, false);
  assert.equal(loading.textContent, "Seeking");
  fire(player, "seeked");
  fixture.frame(5);
  assert.equal(playback.seeking(), true);
  assert.equal(fixture.masked(), true);
  const staleCallback = fixture.pendingFrame();
  playback.seek(80);
  staleCallback(0, { mediaTime: 40 });
  fire(player, "seeked");
  fixture.frame(40);
  assert.equal(fixture.masked(), true);
  assert.equal(playback.timeline().position, 80);
  fixture.frame(80);
  assert.equal(playback.seeking(), false);
  assert.equal(fixture.masked(), false);
  assert.equal(loading.hidden, true);
  assert.equal(loading.textContent, "Adapting");
});

test("adapted restart masks preroll and a paused video only releases fallback after actual readiness", async () => {
  const fixture = await adaptedFixture(false, true);
  const { playback, player } = fixture;
  playback.pause();
  playback.seek(60);
  fixture.frame(0);
  fixture.expireFrames();
  assert.equal(fixture.masked(), true);
  fixture.start(60);
  assert.equal(playback.seeking(), true);
  fixture.frame(55);
  assert.equal(fixture.masked(), true);
  fixture.expireFrames();
  assert.equal(fixture.masked(), false);
  assert.equal(playback.seeking(), false);
  assert.equal(player.paused, true);
});

test("the last decoded frame is held once across rapid seeks and freed only at the confirmed target", async () => {
  for (const direct of [true, false]) {
    const fixture = await adaptedFixture(direct, true);
    const { playback, player, seekFrame, draws } = fixture;
    player.currentTime = 5;
    playback.seek(60);
    assert.equal(seekFrame.hidden, false);
    assert.deepEqual(draws, [{ position: 5, width: 1920, height: 1080 }]);
    assert.equal(fixture.masked(), true);
    const obsolete = fixture.pendingFrame();
    playback.seek(80);
    assert.equal(seekFrame.hidden, false);
    assert.equal(draws.length, 1);
    obsolete(0, { mediaTime: 60 });
    assert.equal(seekFrame.hidden, false);
    if (!direct) fixture.start(80);
    else fire(player, "seeked");
    fixture.frame(80);
    assert.equal(seekFrame.hidden, true);
    assert.equal(seekFrame.width, 0);
    assert.equal(seekFrame.height, 0);
    assert.equal(fixture.masked(), false);
    playback.seek(20);
    assert.equal(draws.length, 2);
    assert.equal(draws[1].position, 80);
    playback.stop();
    assert.equal(seekFrame.hidden, true);
    assert.equal(seekFrame.width, 0);
  }
});

test("unavailable canvas or an unsuitable frame safely falls back to the hidden video and clears on failure", async () => {
  for (const canvasOptions of [{ unsupported: true }, { failure: true }, { foreign: true }, { noFrame: true }]) {
    const fixture = await adaptedFixture(true, true, canvasOptions);
    const { playback, player, seekFrame, draws } = fixture;
    if (canvasOptions.foreign) player.currentSrc = player.src = "https://other.invalid/video.mp4";
    if (canvasOptions.noFrame) player.readyState = 1;
    playback.seek(60);
    assert.equal(draws.length, 0);
    assert.equal(seekFrame.hidden, true);
    assert.equal(fixture.masked(), true);
    fire(player, "error");
    assert.equal(fixture.masked(), false);
    assert.equal(seekFrame.width, 0);
    assert.equal(seekFrame.height, 0);
  }
});

test("failure clears a pending video seek mask and loading indicator without a successful settle", async () => {
  const fixture = await adaptedFixture(false, true);
  const events = [];
  fixture.player.addEventListener("playback-seek-finished", event => events.push(event.detail.completed));
  fixture.playback.seek(60);
  assert.equal(fixture.masked(), true);
  fire(fixture.player, "error");
  assert.equal(fixture.masked(), false);
  assert.equal(fixture.playback.seeking(), false);
  assert.equal(fixture.loading.hidden, true);
  assert.deepEqual(events, [false]);
});

test("a replaced source cannot record progress or consumed time until the actual seek finishes", () => {
  const observations = [], deliveries = [];
  let pending = false;
  const player = Object.assign(new EventTarget(), {
    dataset: { progressUrl: "/synthetic-progress" },
    readyState: 3, seeking: false, paused: false, currentTime: 10, duration: 100,
    currentSrc: "blob:fixture", src: "blob:fixture", playbackRate: 1
  });
  const document = {
    addEventListener() {}, querySelector: () => null, body: { dataset: { profileId: "1" } }
  };
  const window = Object.assign(new EventTarget(), { matchMedia: () => ({ matches: false }) });
  const context = {
    document, window, navigator: {}, player, progressStamps: () => () => ({}),
    randomPlaybackId: () => "synthetic",
    createMediaPlayback: () => ({ seeking: () => pending }),
    ProgressDelivery: class { reset() {} save(values) { deliveries.push(values.position); } },
    PlaybackConsumption: class {
      observe(sample) { observations.push(sample.position); }
      discontinue() {}
      payload() { return {}; }
      coverage() { return {}; }
    },
    performance: { now: () => 1000 }, AbortController
  };
  const progress = vm.runInNewContext(js("application.js") + "\ntrackPlaybackProgress(player, { signal: new AbortController().signal })", context);
  fire(player, "timeupdate");
  assert.deepEqual(deliveries, [10]);
  assert.deepEqual(observations, [10]);
  pending = true;
  player.currentTime = 0;
  fire(player, "pause");
  player.currentTime = 90;
  fire(player, "playing");
  fire(player, "timeupdate");
  fire(player, "ended");
  progress.save();
  assert.deepEqual(deliveries, [10]);
  assert.deepEqual(observations, [10]);
  pending = false;
  player.seeking = true;
  fire(player, "pause");
  assert.deepEqual(deliveries, [10]);
  player.seeking = false;
  fire(player, "timeupdate");
  assert.deepEqual(deliveries, [10, 90]);
  assert.deepEqual(observations, [10, 90]);
});

test("audio progress reload preserves actual cumulative proof and playback id, then an explicit restart gets new identifiers", () => {
  const deliveries = [];
  let sequence = 0;
  const track = { progressUrl: "/titulo/7/actividad", playbackUrl: "/titulo/7/reproduccion", streamUrl: "/titulo/7/stream", resume: 0 };
  function session() {
    let clock = 0;
    const player = Object.assign(new EventTarget(), { dataset: {}, readyState: 3, seeking: false,
      paused: false, ended: false, currentTime: 0, duration: 100, playbackRate: 1 });
    const document = { addEventListener() {}, querySelector: () => null, body: { dataset: { profileId: "1" } } };
    const window = Object.assign(new EventTarget(), { matchMedia: () => ({ matches: false }) });
    const context = {
      document, window, navigator: {}, player, progressStamps: () => () => ({}),
      randomPlaybackId: () => (++sequence).toString(16).padStart(32, "0"),
      createMediaPlayback: () => ({ seeking: () => false, load(_, options) {
        player.src = options.originalUrl; player.currentSrc = player.src; player.currentTime = options.position; player.paused = !options.autoplay;
      } }),
      ProgressDelivery: class { reset() {} save(values) { deliveries.push(JSON.parse(JSON.stringify(values))); } },
      performance: { now: () => clock }, AbortController
    };
    const progress = vm.runInNewContext(js("playback_consumption.js") + "\n" + js("application.js") + "\ntrackPlaybackProgress(player, { onListen: () => {}, signal: new AbortController().signal })", context);
    return { progress, player, observe(position, seconds) { clock = seconds * 1000; player.currentTime = position; fire(player, "timeupdate"); } };
  }
  const first = session();
  first.progress.changeSource(track);
  for (let i = 0; i <= 40; i++) first.observe(i, i);
  const before = deliveries.at(-1);
  const measurement = JSON.parse(JSON.stringify(first.progress.measurementFor(track)));
  const after = session();
  after.progress.changeSource({ ...track, resume: 40 }, { autoplay: true, recovering: true, measurement });
  assert.equal(after.player.paused, false);
  for (let i = 0; i <= 40; i++) after.observe(40 + i, i);
  const continued = deliveries.at(-1);
  assert.equal(continued.playback_id, before.playback_id);
  assert.equal(continued.playback_consumption.id, before.playback_consumption.id);
  assert.equal(Object.values(continued.playback_consumption.months).reduce((sum, value) => sum + value, 0), 80000);
  assert.deepEqual(continued.playback_coverage.ranges, [[0, 80000]]);
  after.progress.restart();
  after.observe(0, 41); after.observe(1, 42);
  const replay = deliveries.at(-1);
  assert.notEqual(replay.playback_id, before.playback_id);
  assert.notEqual(replay.playback_consumption.id, before.playback_consumption.id);
  assert.deepEqual(replay.playback_coverage.ranges, [[0, 1000]]);
  const invalid = session();
  invalid.progress.changeSource({ ...track, resume: 40 }, { autoplay: true, recovering: true, measurement: { ...measurement, trackId: "8" } });
  assert.equal(invalid.player.paused, true);
});
