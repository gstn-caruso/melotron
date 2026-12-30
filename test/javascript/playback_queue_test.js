const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/playback_queue.js"), "utf8");
const PlaybackQueue = vm.runInNewContext(script + "\nPlaybackQueue", { Array, Set, Math });
const track = (id) => ({ streamUrl: id, title: id });
const titles = (tracks) => Array.from(tracks, (track) => track.title);
const a = track("A"), b = track("B"), c = track("C"), d = track("D");

test("empty queue and appended tracks can start playback", () => {
  const queue = new PlaybackQueue();
  assert.equal(queue.length, 0);
  assert.equal(queue.next(), undefined);
  queue.append([a, a, b]);
  assert.deepEqual(titles(queue.upcoming()), ["A", "A", "B"]);
  const [first, second] = queue.upcoming();
  assert.notEqual(first, second);
  queue.select(first);
  assert.equal(queue.next(), second);
  queue.remove(second);
  assert.equal(queue.next().title, "B");
});

test("selecting a playlist preserves appended tracks and excludes extras by default", () => {
  const queue = new PlaybackQueue();
  queue.append([d]);
  const extra = { ...c, playlistExtra: true };
  queue.select(queue.startPlaylist("album", [a, b, extra], b));
  assert.equal(queue.current, b);
  assert.equal(queue.playlistId, "album");
  assert.deepEqual(titles(queue.upcoming()), ["D"]);
  assert.equal(queue.previous(), a);
  assert.equal(queue.startPlaylist("album", [a, b, extra], track("A")), a);
  queue.select(queue.startPlaylist("album", [a, b, extra], extra));
  assert.deepEqual(titles(queue.upcoming()), ["D"]);
});

test("repeat modes wrap next and keep previous semantics", () => {
  const queue = new PlaybackQueue();
  queue.select(queue.startPlaylist("album", [a, b, c], c));
  assert.equal(queue.next(), undefined);
  queue.cycleRepeat();
  assert.equal(queue.repeatMode, "all");
  assert.equal(queue.next(), a);
  assert.deepEqual(titles(queue.upcoming()), ["A", "B"]);
  queue.move(a, 1);
  assert.deepEqual(titles(queue.upcoming()), ["B", "A"]);
  queue.cycleRepeat();
  assert.equal(queue.repeatMode, "track");
  queue.cycleRepeat();
  assert.equal(queue.repeatMode, "off");
});

test("shuffle only changes upcoming tracks and turning it off restores order", () => {
  const queue = new PlaybackQueue({ random: () => 0 });
  queue.select(queue.startPlaylist("album", [a, b, c, d], a));
  queue.toggleShuffle();
  assert.equal(queue.shuffleEnabled, true);
  assert.equal(queue.current, a);
  assert.deepEqual(titles(queue.upcoming()), ["C", "D", "B"]);
  queue.remove(c);
  queue.toggleShuffle();
  assert.deepEqual(titles(queue.upcoming()), ["B", "D"]);
});

test("move edits the restored order, snapshots cannot mutate the queue, and clear preserves modes", () => {
  const queue = new PlaybackQueue({ random: () => 0 });
  queue.select(queue.startPlaylist("album", [a, b, c, d], a));
  queue.toggleShuffle();
  queue.move(b, 0);
  queue.toggleShuffle();
  assert.deepEqual(titles(queue.upcoming()), ["B", "C", "D"]);
  queue.upcoming().pop();
  assert.equal(queue.length, 4);
  queue.move(d, 99);
  assert.deepEqual(titles(queue.upcoming()), ["B", "C", "D"]);
  queue.cycleRepeat();
  queue.clear();
  assert.equal(queue.current, undefined);
  assert.equal(queue.playlistId, undefined);
  assert.equal(queue.length, 0);
  assert.equal(queue.repeatMode, "all");
});

test("two occurrences of the same track in a saved playlist can be selected independently", () => {
  const queue = new PlaybackQueue();
  const first = { ...a, playlistEntryId: "1" };
  const last = { ...a, playlistEntryId: "3" };
  const tracks = [first, b, last];
  queue.select(queue.startPlaylist("playlist-1", tracks, first));
  assert.equal(queue.startPlaylist("playlist-1", tracks, { ...last }), last);
});

test("stop after current track is one-shot and takes precedence over repeat", () => {
  const queue = new PlaybackQueue();
  assert.equal(queue.toggleStopAfterCurrent(), false);
  queue.select(queue.startPlaylist("album", [a, b], a));
  queue.cycleRepeat();
  queue.cycleRepeat();
  assert.equal(queue.repeatMode, "track");
  assert.equal(queue.toggleStopAfterCurrent(), true);
  assert.equal(queue.stopAfterCurrent, true);
  assert.equal(queue.shouldAdvanceAfterEnd(), false);
  assert.equal(queue.stopAfterCurrent, false);
  assert.equal(queue.current, a);
  assert.equal(queue.next(), b);
  assert.equal(queue.shouldAdvanceAfterEnd(), true);
});

test("manual selection and stop clear the one-shot request, while moving the queue preserves it", () => {
  const queue = new PlaybackQueue();
  queue.select(queue.startPlaylist("album", [a, b, c], a));
  queue.toggleStopAfterCurrent();
  queue.move(c, 0);
  assert.equal(queue.stopAfterCurrent, true);
  queue.select(queue.next());
  assert.equal(queue.current, c);
  assert.equal(queue.stopAfterCurrent, false);
  queue.toggleStopAfterCurrent();
  assert.equal(queue.toggleStopAfterCurrent(), false);
  queue.toggleStopAfterCurrent();
  queue.clear();
  assert.equal(queue.stopAfterCurrent, false);
});
