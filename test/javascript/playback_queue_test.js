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

const consumptionScript = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/playback_consumption.js"), "utf8");
const MusicReloadSession = vm.runInNewContext(consumptionScript + "\n" + script + "\nMusicReloadSession", { Array, Set, Map, Math });
const audioTrack = (id, entry) => ({ title: `Track ${id}`, artist: "Synthetic", filename: "sound.wav", playlistEntryId: entry,
  streamUrl: `/titulo/${id}/stream`, playbackUrl: `/titulo/${id}/reproduccion`, progressUrl: `/titulo/${id}/actividad`,
  detailsUrl: `/titulo/${id}`, release: { id: "album-3", title: "Synthetic Album", cover: `/coleccion/3/portada?v=PRIVATE-TOKEN` } });
function handoffFixture() {
  const values = new Map();
  const storage = { setItem: (key, value) => values.set(key, value), getItem: (key) => values.get(key), removeItem: (key) => values.delete(key) };
  let now = 100000, pathname = "/inicio";
  const session = (profile = "1") => new MusicReloadSession({ profile, pathname: () => pathname, storage, clock: () => now });
  return { values, storage, session, advance: (ms) => now += ms, navigate: (path) => pathname = path };
}

test("reload handoff retains exact duplicate occurrence, queue ordering and one-shot mode without saved URL credentials", () => {
  const f = handoffFixture();
  const queue = new PlaybackQueue();
  const first = audioTrack(1, "1"), second = audioTrack(2, "2"), duplicate = audioTrack(1, "3");
  queue.select(queue.startPlaylist("playlist-1", [first, second, duplicate], second));
  queue.cycleRepeat();
  queue.toggleStopAfterCurrent();
  queue.move(duplicate, 1);
  queue.toggleShuffle();
  const original = queue.snapshot();
  f.navigate("/coleccion/3");
  const measurement = { trackId: "2", playbackId: "a".repeat(32), consumption: { id: "b".repeat(32), months: {}, ranges: [] } };
  f.session().save(original, 34.5, true, measurement);
  assert.doesNotMatch(Array.from(f.values.values())[0], /PRIVATE-TOKEN|sound.wav|streamUrl|progressUrl|playbackUrl|detailsUrl/);
  const restored = f.session().take(true);
  assert.equal(restored.playing, true);
  assert.equal(restored.measurement.playbackId, measurement.playbackId);
  assert.equal(f.values.size, 0);
  const copy = new PlaybackQueue();
  assert.equal(copy.restore(restored.queue), true);
  assert.equal(copy.current.playlistEntryId, "2");
  assert.equal(copy.current.resume, 34.5);
  assert.equal(copy.stopAfterCurrent, true);
  assert.equal(copy.repeatMode, "all");
  assert.equal(copy.shuffleEnabled, true);
  assert.deepEqual(Array.from(copy.upcoming(), (track) => track.playlistEntryId), Array.from(queue.upcoming(), (track) => track.playlistEntryId));
  assert.equal(copy.current.playbackUrl, "/titulo/2/reproduccion");
});

test("reload handoff follows only the same legacy album identity to its canonical resource", () => {
  const f = handoffFixture();
  const queue = new PlaybackQueue();
  queue.select(queue.startPlaylist("album-3", [audioTrack(1, "1")]));
  const save = () => {
    f.navigate("/coleccion/3");
    f.session().save(queue.snapshot(), 14, false);
  };
  save(); f.navigate("/albums/3"); assert.equal(f.session().take(true).playing, false);
  save(); f.navigate("/albums/4"); assert.equal(f.session().take(true), undefined);
  save(); f.navigate("/albums/3"); assert.equal(f.session().take(false), undefined);
  save(); f.navigate("/albums/3"); assert.equal(f.session("2").take(true), undefined);
  save(); f.navigate("/albums/3"); f.advance(120001); assert.equal(f.session().take(true), undefined);
  const proof = { trackId: "1", playbackId: "a".repeat(32), consumption: { id: "b".repeat(32), months: {}, ranges: [] } };
  f.navigate("/coleccion/3"); f.session().save(queue.snapshot(), 14, true, proof, true);
  f.navigate("/albums/3");
  assert.equal(f.session().reviseCheckpoint(queue.current, proof, { paused: true }), false);
  assert.equal(f.session().take(true).measurement.playbackId, proof.playbackId);
  f.navigate("/coleccion/3"); f.session().save(queue.snapshot(), 14, false, undefined, true);
  f.navigate("/albums/3");
  const arrival = f.session(); assert.equal(arrival.take(false, true), undefined);
  assert.equal(arrival.arrivedFromInterfaceRefresh, false);
  f.navigate("/albums/3"); f.session().save(queue.snapshot(), 14, false);
  f.navigate("/coleccion/3"); assert.equal(f.session().take(true), undefined);
  f.navigate("/explorar"); f.session().save(queue.snapshot(), 14, false);
  f.navigate("/inicio"); assert.equal(f.session().take(true), undefined);
});

test("reload handoff fails closed for other profiles, navigation, stale or unsupported paths; paused remains paused", () => {
  const f = handoffFixture();
  const queue = new PlaybackQueue();
  queue.select(queue.startPlaylist("album-3", [audioTrack(1, "1")]));
  const save = () => f.session().save(queue.snapshot(), 14, false);
  save(); assert.equal(f.session().take(false), undefined);
  save(); assert.equal(f.session("2").take(true), undefined);
  save(); f.advance(120001); assert.equal(f.session().take(true), undefined);
  save(); f.navigate("/buscar"); assert.equal(f.session().take(true), undefined);
  save(); assert.equal(f.session().take(true).playing, false);
  queue.current.streamUrl = "https://example.invalid/token";
  save(); assert.equal(f.values.size, 0);
});

test("a tracked asset invalidation can consume a marked interface-refresh handoff on the same destination only", () => {
  const f = handoffFixture();
  const queue = new PlaybackQueue();
  queue.select(queue.startPlaylist("album-3", [audioTrack(1, "1")]));
  const save = (explicit) => f.session().save(queue.snapshot(), 14, false, undefined, explicit);
  save(false);
  assert.equal(f.session().take(false, true), undefined);
  save(true);
  assert.equal(f.session().take(false, false), undefined);
  save(true);
  assert.equal(f.session("other").take(false, true), undefined);
  save(true);
  f.navigate("/buscar");
  assert.equal(f.session().take(false, true), undefined);
  save(true);
  f.advance(120001);
  assert.equal(f.session().take(false, true), undefined);
  save(true);
  const recovered = f.session().take(false, true);
  assert.equal(recovered.queue.tracks[0].resume, 14);
  assert.equal(recovered.playing, false);
  assert.equal(f.session().take(false, true), undefined);
});

test("explicit refresh intent survives an absent or oversized queue without restoring any audio", () => {
  const f = handoffFixture();
  const marker = (snapshot, position) => f.session().save(snapshot, position, false, undefined, true);
  const longText = "x".repeat(512);
  const longTrack = { ...audioTrack(1, "1"), title: longText, artist: longText, release: { title: longText } };
  for (const [snapshot, position] of [[undefined, undefined], [{ current: 0, tracks: Array(2001).fill(audioTrack(1, "1")) }, 8],
    [{ current: 0, tracks: Array(400).fill(longTrack) }, 8],
    [{ current: 0, tracks: [null] }, 8],
    [{ current: 0, tracks: [{ streamUrl: "https://invalid.example/token" }] }, 5]]) {
    marker(snapshot, position);
    const arrival = f.session();
    assert.equal(arrival.take(false, true), undefined);
    assert.equal(arrival.arrivedFromInterfaceRefresh, true);
    assert.equal(f.values.size, 0);
  }
  // Browser quota failure must leave the tiny intent instead of losing it.
  const write = f.storage.setItem;
  f.storage.setItem = (key, value) => { if (value.includes('"queue"')) throw new Error("quota"); write(key, value); };
  marker({ current: 0, tracks: [audioTrack(1, "1")] }, 8);
  const quota = f.session(); assert.equal(quota.take(false, true), undefined);
  assert.equal(quota.arrivedFromInterfaceRefresh, true);
  f.storage.setItem = write;
  marker(); f.navigate("/buscar");
  const changedPath = f.session(); changedPath.take(false, true);
  assert.equal(changedPath.arrivedFromInterfaceRefresh, false);
  marker();
  const arbitrary = f.session(); arbitrary.take(false, false);
  assert.equal(arbitrary.arrivedFromInterfaceRefresh, false);
  marker();
  const other = f.session("other"); other.take(false, true);
  assert.equal(other.arrivedFromInterfaceRefresh, false);
  marker(); f.advance(120001);
  const expired = f.session(); expired.take(false, true);
  assert.equal(expired.arrivedFromInterfaceRefresh, false);
});


test("a recent proven same-session checkpoint may change only intent; wrong identity, proof or age cannot be revised", () => {
  const f = handoffFixture();
  const queue = new PlaybackQueue();
  const track = audioTrack(1, "11");
  queue.select(queue.startPlaylist("album-3", [track]));
  const measurement = { trackId: "1", playbackId: "a".repeat(32), consumption: { id: "b".repeat(32), months: {}, ranges: [] } };
  const save = () => f.session().save(queue.snapshot(), 14, true, measurement);
  save(); const original = JSON.parse(Array.from(f.values.values())[0]);
  assert.equal(f.session().reviseCheckpoint(track, measurement, { paused: true }), true);
  const paused = JSON.parse(Array.from(f.values.values())[0]);
  assert.equal(paused.time, original.time); assert.equal(paused.position, original.position);
  assert.equal(paused.playing, false); assert.deepEqual(paused.measurement, original.measurement);
  assert.equal(f.session().reviseCheckpoint(track, measurement, { interfaceRefresh: true }), true);
  const marked = f.session().take(false, true); assert.equal(marked.playing, false); assert.equal(marked.queue.tracks[0].resume, 14);
  save(); assert.equal(f.session().reviseCheckpoint(audioTrack(1, "12"), measurement, { interfaceRefresh: true }), false);
  assert.equal(f.session().reviseCheckpoint(track, { ...measurement, playbackId: "c".repeat(32) }, { paused: true }), false);
  assert.equal(f.session("other").reviseCheckpoint(track, measurement, { paused: true }), false);
  const key = Array.from(f.values.keys())[0];
  const invalid = JSON.parse(f.values.get(key)); invalid.measurement.consumption.ranges = [[0, 90000]];
  f.values.set(key, JSON.stringify(invalid));
  assert.equal(f.session().reviseCheckpoint(track, measurement, { interfaceRefresh: true }), false);
  save(); f.advance(120001); assert.equal(f.session().reviseCheckpoint(track, measurement, { paused: true }), false);
});
