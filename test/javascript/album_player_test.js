const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

function playerFixture({ storage, reload = false, sameDestinationNavigation = false, profile = "1", video = false, historicalPosition = 0, timestamp = Date.now() } = {}) {
  const calls = [];
  const documentEvents = new Map();
  const document = { body: { dataset: { profileId: profile } }, activeElement: undefined, querySelector: () => undefined,
    addEventListener(event, fn) { documentEvents.set(event, fn); } };
  const pageEvents = new Map();
  let now = timestamp;
  class Control {
    constructor() {
      this.dataset = {};
      this.style = { setProperty() {} };
      this.classList = { add() {}, remove() {} };
      this.attributes = new Map();
      this.listeners = new Map();
      this.nodes = new Map();
      this.children = [];
    }
    querySelector(selector) {
      if (!this.nodes.has(selector)) this.nodes.set(selector, new Control());
      return this.nodes.get(selector);
    }
    querySelectorAll() { return []; }
    getAttribute(key) { return this.attributes.get(key); }
    setAttribute(key, value) { this.attributes.set(key, value); }
    removeAttribute(key) { this.attributes.delete(key); }
    toggleAttribute() {}
    focus() { document.activeElement = this; }
    addEventListener(event, action) {
      if (!this.listeners.has(event)) this.listeners.set(event, []);
      this.listeners.get(event).push(action);
    }
    fire(event, args = {}) { this.listeners.get(event)?.forEach((action) => action(args)); }
    matches(selector) { return selector === "[data-queue-action='move'][aria-pressed='true']" && this.dataset.queueAction === "move" && this.getAttribute("aria-pressed") === "true"; }
    closest() { return null; }
    setPointerCapture() {}
    contains() { return false; }
    replaceChildren(...children) { this.children = children; }
  }
  const session = new Control();
  session.hidden = video;
  const dock = session.querySelector("[data-album-dock]");
  const audio = session.querySelector("[data-music-audio]");
  Object.assign(audio, { paused: true, ended: false, duration: 120, currentTime: 0, readyState: 1 });
  const queue = session.querySelector("[data-album-queue]");
  queue.hidden = true;
  // Queue opening renders actual entry controls with stable identity.
  const template = new Control();
  template.cloneNode = () => {
    const entry = new Control();
    entry.closest = (selector) => selector === ".album-queue-entry" ? entry : null;
    entry.getBoundingClientRect = () => ({ top: 0, height: 50 });
    const baseQuery = entry.querySelector.bind(entry);
    entry.querySelector = (selector) => {
      if (selector.includes(":not(:disabled)")) {
        const control = entry.querySelector(selector.replace(":not(:disabled)", ""));
        return control.disabled ? null : control;
      }
      const action = selector.match(/data-queue-action=['"]([^'"]+)['"]/);
      const control = baseQuery(action ? action[1] : selector);
      if (action) control.dataset.queueAction = action[1];
      control.closest = (target) => {
        if (target === ".album-queue-entry") return entry;
        if (target === "[data-queue-action='move']") return control.dataset.queueAction === "move" ? control : null;
        return control;
      };
      return control;
    };
    return entry;
  };
  queue.querySelector("[data-queue-entry-template]").content = { firstElementChild: template };
  const queueTracks = queue.querySelector("[data-queue-tracks]");
  const queueQuery = queueTracks.querySelector.bind(queueTracks);
  queueTracks.querySelector = (selector) => selector === "[data-queue-action='move'][aria-pressed='true']"
    ? queueTracks.children.map((entry) => entry.querySelector("[data-queue-action='move']")).find((grip) => grip.matches(selector))
    : queueQuery(selector);
  queueTracks.contains = (entry) => queueTracks.children.includes(entry);
  document.elementFromPoint = () => queueTracks.children[1];
  session.querySelector("[data-queue-status]").dataset.movedLabel = "Moved %{title} to position %{position}";
  const view = new Control();
  view.dataset.playlistId = "playlist";
  const tracks = ["A", "B", "C"].map((title, index) => {
    const row = new Control();
    const base = `/titulo/${index + 1}`;
    Object.assign(row.dataset, { title, artist: "Synthetic", streamUrl: `${base}/stream`, detailsUrl: base,
      playbackUrl: `${base}/reproduccion`, progressUrl: `${base}/actividad`, resume: String(historicalPosition) });
    row.matches = (selector) => selector === "a";
    row.closest = () => ({ dataset: { releaseId: "playlist", releaseTitle: "Synthetic", releaseCover: "cover" } });
    return row;
  });
  const albumPlay = new Control();
  albumPlay.closest = () => view;
  view.querySelector = (selector) => selector === "[data-album-play]" ? albumPlay : null;
  view.querySelectorAll = (selector) => ["[data-audio-track]", "a[data-stream-url]"].includes(selector) ? tracks : [];
  const repeat = dock.querySelector("[data-audio-repeat]");
  repeat.dataset = { offLabel: "Repeat off", allLabel: "Repeat queue", trackLabel: "Repeat track" };
  const stopAfter = dock.querySelector("[data-audio-stop-after]");
  stopAfter.dataset = { enableLabel: "After track: stop playback", disableLabel: "Cancel stop after this track" };
  stopAfter.setAttribute("aria-label", stopAfter.dataset.enableLabel);
  const progress = {
    changeSource(track, { autoplay = true } = {}) { calls.push(`source:${track.title}`); audio.dataset.progressUrl = track.progressUrl; audio.src = track.streamUrl; audio.currentSrc = audio.src; audio.currentTime = Number(track.resume) || 0; audio.ended = false; audio.paused = true; if (autoplay) this.playback.play(); },
    restart() { calls.push("restart"); audio.ended = false; },
    save() {},
    playback: {
      seeking() { return false; },
      play() { calls.push("play"); audio.paused = false; audio.ended = false; audio.readyState = 3; },
      pause() { calls.push("pause"); audio.paused = true; },
      stop() { calls.push("stop"); audio.paused = true; }
    }
  };
  const source = ["playback_queue.js", "album_player.js"].map((file) => fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts", file), "utf8")).join("\n");
  const initialize = vm.runInNewContext(source + "\ninitializeAlbumPlayer", {
    document, window: { sessionStorage: storage, location: { pathname: "/inicio" }, addEventListener: (event, fn) => pageEvents.set(event, fn), matchMedia: () => ({ matches: false, addEventListener() {} }) }, navigator: {}, Date: class extends Date { static now() { return now; } },
    clearTimeout() {}, setTimeout() {}, trackPlaybackProgress: () => progress, playbackTime: String, showMediaMetadata() {}, focusControl: (control) => control.focus()
  });
  const player = initialize(session, { reload, sameDestinationNavigation });
  const showPage = (page, video = false) => player.showPage(page, { video, autoplay: false });
  const end = () => { audio.ended = true; audio.paused = true; audio.fire("ended"); };
  const click = (control) => control.fire("click", { button: 0, preventDefault() {} });
  const queueAction = (index, action) => {
    const button = queueTracks.children[index].querySelector(`[data-queue-action='${action}']`);
    button.focus();
    queueTracks.fire("click", { target: button });
  };
  return { calls, audio, dock, session, repeat, stopAfter, tracks, albumPlay, view, showPage, end, click, queue, queueTracks, queueAction, document, arrival: player.arrivedFromInterfaceRefresh, advance: (ms) => now += ms, timestamp: () => now, visibilityHidden: () => { document.visibilityState = "hidden"; documentEvents.get("visibilitychange")?.(); }, markRefresh: () => player.willReloadInterface(), pagehide: () => pageEvents.get("pagehide")?.({ persisted: false }) };
}

test("stop-after is first priority on actual ended event and is one-shot; navigation retains it", () => {
  const f = playerFixture();
  f.showPage(f.view);
  assert.equal(f.stopAfter.disabled, true);
  f.click(f.albumPlay);
  assert.equal(f.stopAfter.disabled, false);
  f.click(f.repeat);
  f.click(f.repeat);
  assert.equal(f.repeat.title, "Repeat track");
  f.click(f.stopAfter);
  assert.equal(f.stopAfter.getAttribute("aria-pressed"), "true");
  assert.equal(f.stopAfter.getAttribute("aria-label"), "After track: stop playback");
  assert.equal(f.stopAfter.title, "Cancel stop after this track");
  f.showPage(undefined);
  assert.equal(f.stopAfter.getAttribute("aria-pressed"), "true");
  const before = f.calls.slice();
  f.end();
  assert.deepEqual(f.calls, before);
  assert.equal(f.stopAfter.getAttribute("aria-pressed"), "false");
  assert.equal(f.stopAfter.getAttribute("aria-label"), "After track: stop playback");
  assert.equal(f.dock.querySelector("[data-audio-title]").textContent, "A");
  assert.equal(f.audio.paused, true);
  f.click(f.dock.querySelector("[data-audio-play]"));
  f.end();
  assert.deepEqual(f.calls.slice(-4), ["restart", "play", "restart", "play"]);
});

test("manual next cancels one-shot; queue repeats whole list and video hides/pauses without resuming", () => {
  const f = playerFixture();
  f.showPage(f.view);
  f.click(f.albumPlay);
  f.click(f.stopAfter);
  f.click(f.dock.querySelector("[data-audio-next]"));
  assert.equal(f.stopAfter.getAttribute("aria-pressed"), "false");
  assert.equal(f.dock.querySelector("[data-audio-title]").textContent, "B");
  f.click(f.repeat);
  f.end();
  assert.equal(f.dock.querySelector("[data-audio-title]").textContent, "C");
  f.end();
  assert.equal(f.dock.querySelector("[data-audio-title]").textContent, "A");
  f.showPage(undefined, true);
  assert.equal(f.session.hidden, true);
  assert.equal(f.audio.paused, true);
  const before = f.calls.slice();
  f.end();
  f.showPage(undefined);
  assert.equal(f.session.hidden, false);
  assert.deepEqual(f.calls, before);
  assert.equal(f.audio.paused, true);
});

test("the grip reorders by keyboard, announces position and keeps focus at boundaries", () => {
  const f = playerFixture();
  f.showPage(f.view);
  f.click(f.albumPlay);
  f.click(f.dock.querySelector("[data-queue-toggle]"));
  const titles = () => f.queueTracks.children.map((entry) => entry.querySelector("[data-queue-title]").textContent);
  const key = (name) => f.queueTracks.fire("keydown", { target: f.document.activeElement, key: name, preventDefault() {} });
  assert.deepEqual(titles(), ["B", "C"]);
  f.queueAction(1, "move");
  key("ArrowUp");
  assert.deepEqual(titles(), ["C", "B"]);
  assert.equal(f.document.activeElement.dataset.queueAction, "move");
  assert.equal(f.document.activeElement.getAttribute("aria-pressed"), "true");
  assert.equal(f.session.querySelector("[data-queue-status]").textContent, "Moved C to position 1");
  key("ArrowUp");
  assert.deepEqual(titles(), ["C", "B"]);
  key("ArrowDown");
  assert.deepEqual(titles(), ["B", "C"]);
  f.queueAction(0, "remove");
  assert.deepEqual(titles(), ["C"]);
  f.end();
  assert.equal(f.dock.querySelector("[data-audio-title]").textContent, "C");
});

test("touch movement starts on a grip, commits only on release, and cancellation preserves order", () => {
  const f = playerFixture();
  f.showPage(f.view);
  f.click(f.albumPlay);
  f.click(f.dock.querySelector("[data-queue-toggle]"));
  const titles = () => f.queueTracks.children.map((entry) => entry.querySelector("[data-queue-title]").textContent);
  const grip = () => f.queueTracks.children[0].querySelector("[data-queue-action='move']");
  const gesture = (type, target, y) => f.queueTracks.fire(type, { target, pointerType: "touch", pointerId: 7, isPrimary: true, button: 0, clientX: 10, clientY: y, preventDefault() {} });
  gesture("pointerdown", f.queueTracks.children[0].querySelector("[data-queue-action='play']"), 0);
  gesture("pointermove", grip(), 45);
  gesture("pointerup", grip(), 45);
  assert.deepEqual(titles(), ["B", "C"]);
  gesture("pointerdown", grip(), 0);
  gesture("pointermove", grip(), 45);
  assert.deepEqual(titles(), ["B", "C"]);
  gesture("pointercancel", grip(), 45);
  gesture("pointerup", grip(), 45);
  assert.deepEqual(titles(), ["B", "C"]);
  gesture("pointerdown", grip(), 0);
  gesture("pointermove", grip(), 45);
  gesture("pointerup", grip(), 45);
  assert.deepEqual(titles(), ["C", "B"]);
  assert.equal(f.session.querySelector("[data-queue-status]").textContent, "Moved B to position 2");
  assert.equal(f.document.activeElement, f.queueTracks.children[1].querySelector("[data-queue-action='move']"));
});

function tabStorage() {
  const values = new Map();
  return { setItem: (key, value) => values.set(key, value), getItem: (key) => values.get(key), removeItem: (key) => values.delete(key) };
}

test("hard reload reconstructs the current track once; explicitly paused audio never autoplays", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage });
  first.showPage(first.view);
  first.click(first.albumPlay);
  first.click(first.dock.querySelector("[data-audio-next]"));
  first.audio.currentTime = 37;
  first.click(first.stopAfter);
  first.click(first.repeat);
  first.click(first.dock.querySelector("[data-audio-play]"));
  assert.equal(first.audio.paused, true);
  first.pagehide();
  const restored = playerFixture({ storage, reload: true });
  restored.showPage(restored.view);
  assert.deepEqual(restored.calls, ["source:B"]);
  assert.equal(restored.audio.currentTime, 37);
  assert.equal(restored.audio.paused, true);
  assert.equal(restored.stopAfter.getAttribute("aria-pressed"), "true");
  assert.equal(restored.repeat.title, "Repeat queue");
  restored.click(restored.dock.querySelector("[data-audio-play]"));
  assert.deepEqual(restored.calls, ["source:B", "play"]);
  restored.end();
  assert.equal(restored.audio.paused, true);
  assert.equal(restored.stopAfter.getAttribute("aria-pressed"), "false");
});

test("entering video invalidates reload handoff and a different profile cannot restore audio", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage });
  first.showPage(first.view);
  first.click(first.albumPlay);
  first.audio.currentTime = 15;
  first.pagehide();
  const other = playerFixture({ storage, reload: true, profile: "2" });
  assert.deepEqual(other.calls, []);
  first.showPage(undefined, true);
  first.pagehide();
  const videoReload = playerFixture({ storage, reload: true, video: true });
  assert.deepEqual(videoReload.calls, []);
});

test("every fresh song selection starts at zero regardless of saved history; pause and resume keep the current position", () => {
  const f = playerFixture({ historicalPosition: 64 });
  f.showPage(f.view);
  f.click(f.albumPlay);
  assert.equal(f.audio.currentTime, 0);
  f.audio.currentTime = 19;
  f.click(f.dock.querySelector("[data-audio-play]"));
  f.click(f.dock.querySelector("[data-audio-play]"));
  assert.equal(f.audio.currentTime, 19);
  f.click(f.dock.querySelector("[data-audio-next]"));
  assert.equal(f.audio.currentTime, 0);
  f.audio.currentTime = 17;
  f.click(f.tracks[0]);
  assert.equal(f.audio.currentTime, 0);
  f.click(f.dock.querySelector("[data-queue-toggle]"));
  f.queueAction(0, "play");
  assert.equal(f.audio.currentTime, 0);
  f.audio.currentTime = 23;
  f.click(f.dock.querySelector("[data-audio-stop]"));
  f.click(f.albumPlay);
  assert.equal(f.audio.currentTime, 0);
});

test("a marked interface reload restores paused music once, while normal navigation does not", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage });
  first.showPage(first.view);
  first.click(first.albumPlay);
  first.audio.currentTime = 33;
  first.click(first.stopAfter);
  first.click(first.dock.querySelector("[data-audio-play]"));
  first.pagehide();
  const arbitrary = playerFixture({ storage, sameDestinationNavigation: true });
  assert.deepEqual(arbitrary.calls, []);
  assert.equal(arbitrary.arrival, false);
  first.markRefresh(); first.pagehide();
  const marked = playerFixture({ storage, sameDestinationNavigation: true });
  assert.deepEqual(marked.calls, ["source:A"]);
  assert.equal(marked.arrival, true);
  assert.equal(marked.audio.currentTime, 33);
  assert.equal(marked.audio.paused, true);
  assert.equal(marked.stopAfter.getAttribute("aria-pressed"), "true");
  assert.deepEqual(playerFixture({ storage, sameDestinationNavigation: true }).calls, []);
  // If a same-document navigation occurs instead of the intended reload, its
  // marker is retired and cannot authorize a later arbitrary pagehide.
  first.markRefresh(); first.showPage(undefined); first.pagehide();
  assert.deepEqual(playerFixture({ storage, sameDestinationNavigation: true }).calls, []);
});

test("STOP followed by an explicit asset refresh retains intent without restarting song or queue", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage });
  first.showPage(first.view);
  first.click(first.albumPlay);
  first.click(first.dock.querySelector("[data-audio-stop]"));
  first.audio.readyState = 0;
  first.markRefresh(); first.pagehide();
  const next = playerFixture({ storage, sameDestinationNavigation: true });
  assert.deepEqual(next.calls, []);
  assert.equal(next.arrival, true);
  assert.equal(next.audio.paused, true);
  assert.deepEqual(playerFixture({ storage, sameDestinationNavigation: true }).calls, []);
});

test("a native reload can recover a recent ongoing checkpoint even without pagehide; timeupdate writes are throttled", () => {
  const storage = tabStorage();
  let writes = 0;
  const write = storage.setItem;
  storage.setItem = (key, value) => { writes++; write(key, value); };
  const first = playerFixture({ storage });
  first.showPage(first.view); first.click(first.albumPlay);
  first.audio.currentTime = 10; first.audio.fire("playing");
  const initialWrites = writes;
  for (let i = 0; i < 10; i++) { first.audio.currentTime += 0.1; first.audio.fire("timeupdate"); }
  assert.equal(writes, initialWrites);
  first.advance(6000); first.audio.currentTime = 16; first.audio.fire("timeupdate");
  assert.equal(writes, initialWrites + 1);
  // Browser terminated/reloaded the document before pagehide could execute.
  const restored = playerFixture({ storage, reload: true, timestamp: first.timestamp() });
  assert.equal(restored.audio.currentTime, 16);
  assert.equal(restored.audio.paused, false);
});

test("background checkpoint respects explicit pause/stop/skip/video and ordinary navigation without pagehide", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage });
  first.showPage(first.view); first.click(first.albumPlay);
  first.audio.currentTime = 24; first.audio.fire("playing");
  first.click(first.dock.querySelector("[data-audio-play]"));
  const paused = playerFixture({ storage, reload: true });
  assert.equal(paused.audio.currentTime, 24);
  assert.equal(paused.audio.paused, true);
  first.click(first.dock.querySelector("[data-audio-play]")); first.audio.fire("playing");
  first.click(first.dock.querySelector("[data-audio-stop]"));
  assert.deepEqual(playerFixture({ storage, reload: true }).calls, []);
  first.click(first.albumPlay); first.audio.fire("playing");
  first.click(first.dock.querySelector("[data-audio-next]"));
  assert.deepEqual(playerFixture({ storage, reload: true }).calls, []);
  first.audio.fire("playing"); first.showPage(undefined, true);
  assert.deepEqual(playerFixture({ storage, reload: true }).calls, []);
  first.showPage(first.view); first.click(first.albumPlay); first.audio.fire("playing");
  assert.deepEqual(playerFixture({ storage, reload: false }).calls, []);
});

test("an explicit or native pause during an unsettled seek cannot leave an active reload checkpoint", () => {
  for (const native of [false, true]) {
    const storage = tabStorage();
    const first = playerFixture({ storage });
    first.showPage(first.view); first.click(first.albumPlay);
    first.audio.currentTime = 14; first.audio.fire("playing");
    first.audio.seeking = true;
    if (native) { first.audio.paused = true; first.audio.fire("pause"); }
    else first.click(first.dock.querySelector("[data-audio-play]"));
    // No pagehide/visibility or later settled event: do not revive intent.
    const restored = playerFixture({ storage, reload: true });
    assert.equal(restored.audio.paused, true);
  }
});

test("visibilitychange and late audio events after pagehide cannot overwrite a tracked refresh marker", () => {
  const storage = tabStorage();
  const first = playerFixture({ storage }); first.showPage(first.view); first.click(first.albumPlay);
  first.audio.currentTime = 21; first.audio.fire("playing"); first.click(first.stopAfter);
  first.markRefresh(); first.pagehide();
  first.visibilityHidden(); first.audio.fire("timeupdate"); first.audio.paused = true; first.audio.fire("pause");
  const restored = playerFixture({ storage, sameDestinationNavigation: true });
  assert.equal(restored.arrival, true);
  assert.equal(restored.audio.currentTime, 21);
  assert.equal(restored.audio.paused, false);
  assert.equal(restored.stopAfter.getAttribute("aria-pressed"), "true");
});
