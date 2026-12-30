const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");

class Control {
  constructor() {
    this.dataset = {};
    this.style = { setProperty() {} };
    this.classList = { add() {}, remove() {}, contains() { return false; } };
    this.listeners = new Map();
    this.children = new Map();
  }
  querySelector(key) {
    if (!this.children.has(key)) this.children.set(key, new Control());
    return this.children.get(key);
  }
  querySelectorAll() { return []; }
  addEventListener(event, action) { this.listeners.set(event, action); }
  setAttribute() {}
  dispatch(event) { this.listeners.get(event)({}); }
}

test("finished video replay resets its measured playback session; ordinary pause and resume do not", () => {
  const document = new Control();
  const window = { matchMedia: () => ({ matches: false }), clearTimeout() {}, setTimeout() {} };
  const initialize = vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/video_player.js"), "utf8") +
    "\ninitializeVideoPlayer", { document, window, playbackTime: String });
  const view = new Control();
  const player = new Control();
  player.duration = 100; player.currentTime = 40; player.paused = true; player.ended = false;
  player.buffered = { length: 0 };
  player.textTracks = Object.assign([], { addEventListener() {} });
  const calls = [];
  const progress = {
    restart() { calls.push("restart"); },
    playback: {
      timeline: () => ({ position: player.currentTime, duration: player.duration }),
      play() { calls.push("play"); }, pause() { calls.push("pause"); }
    }
  };
  initialize(view, player, progress);
  const toggle = view.querySelector("[data-video-toggle]");
  toggle.dispatch("click");
  assert.deepEqual(calls, ["play"]);
  player.paused = false;
  toggle.dispatch("click");
  assert.deepEqual(calls, ["play", "pause"]);
  player.ended = true;
  player.paused = true;
  toggle.dispatch("click");
  assert.deepEqual(calls, ["play", "pause", "restart", "play"]);
});
