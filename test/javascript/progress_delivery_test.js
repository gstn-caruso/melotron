const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const script = fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/progress_delivery.js"), "utf8");
const ProgressDelivery = vm.runInNewContext(script + "\nProgressDelivery");

function harness(send = async () => true) {
  let sequence = 0;
  let clock = 10000;
  const sent = [];
  const delivery = new ProgressDelivery({
    send: (snapshot) => { sent.push(snapshot); return send(snapshot); },
    clock: () => clock,
    nextStamp: () => ({ progress_session: "session", progress_sequence: ++sequence })
  });
  return { delivery, sent, advance: (duration) => { clock += duration; } };
}
const sample = { url: "track", csrf: "token", position: 5, duration: 100, completed: false, playback_id: "listen" };

test("only confirms a successful capture and retries unchanged failed data with the original stamp", async () => {
  let succeeds = false;
  const { delivery, sent, advance } = harness(async () => succeeds);
  await delivery.save(sample, { force: true });
  assert.equal(sent.length, 1);
  advance(10000);
  succeeds = true;
  await delivery.save(sample);
  assert.equal(sent.length, 2);
  assert.equal(sent[0], sent[1]);
  await delivery.save(sample, { force: true });
  assert.equal(sent.length, 2);
  assert.equal(Object.isFrozen(sent[0]), true);
});

test("the same position from a new player revision is not mistaken for an older acknowledgement", async () => {
  const { delivery, sent } = harness();
  await delivery.save({ ...sample, progress_revision: 1 }, { force: true });
  await delivery.save({ ...sample, progress_revision: 2 }, { force: true });
  assert.deepEqual(sent.map((record) => record.progress_revision), [1, 2]);
  assert.deepEqual(sent.map((record) => record.progress_sequence), [1, 2]);
});

test("periodic captures throttle, but a forced seek uses a new monotonic stamp even when position decreases", async () => {
  const { delivery, sent, advance } = harness();
  await delivery.save(sample);
  advance(100);
  await delivery.save({ ...sample, position: 10 });
  assert.equal(sent.length, 1);
  await delivery.save({ ...sample, position: 2 }, { force: true });
  assert.deepEqual(sent.map((message) => message.position), [5, 2]);
  assert.deepEqual(sent.map((message) => message.progress_sequence), [1, 2]);
});

test("pagehide sends the newest capture immediately even while an older request is pending", async () => {
  let complete;
  const { delivery, sent } = harness((snapshot) => snapshot.progress_sequence === 1 ? new Promise((resolve) => complete = resolve) : Promise.resolve(true));
  const older = delivery.save(sample, { force: true });
  await Promise.resolve();
  await delivery.save({ ...sample, position: 14 }, { force: true, immediate: true });
  assert.deepEqual(sent.map((message) => message.progress_sequence), [1, 2]);
  complete(false);
  await older;
  await delivery.save({ ...sample, position: 14 }, { force: true });
  assert.equal(sent.length, 2);
});

test("pagehide can resend a pending final capture safely, while resetting keeps sequence ascending between tracks", async () => {
  let complete;
  const { delivery, sent } = harness(() => sent.length === 1 ? new Promise((resolve) => complete = resolve) : Promise.resolve(true));
  const older = delivery.save(sample, { force: true });
  await Promise.resolve();
  await delivery.save(sample, { force: true, immediate: true });
  assert.equal(sent[0], sent[1]);
  delivery.reset();
  const next = delivery.save({ ...sample, url: "other-track", playback_id: "another-listen" }, { force: true });
  complete(false);
  await older;
  await next;
  assert.equal(sent[2].progress_sequence, 2);
  assert.equal(sent[2].url, "other-track");
});

test("stamps survive document reloads, and sequences remain monotonic with a clock rollback", () => {
  const storage = new Map();
  let now = 100;
  const context = {
    crypto: { getRandomValues: (words) => words.fill(123) },
    sessionStorage: { getItem: (key) => storage.get(key) || null, setItem: (key, value) => storage.set(key, value) },
    performance: { timeOrigin: 10000, now: () => now }
  };
  const stamps = vm.runInNewContext(script + "\nprogressStamps()", { ...context });
  const first = stamps();
  now -= 50;
  const second = stamps();
  assert.equal(second.progress_session, first.progress_session);
  assert.ok(second.progress_sequence > first.progress_sequence);

  const reloaded = vm.runInNewContext(script + "\nprogressStamps()", { ...context });
  const third = reloaded();
  assert.equal(third.progress_session, first.progress_session);
  assert.ok(third.progress_sequence > second.progress_sequence);
});
