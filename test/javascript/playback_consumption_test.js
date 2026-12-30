const { test } = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");
const path = require("node:path");
const PlaybackConsumption = vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../../app/assets/javascripts/playback_consumption.js"), "utf8") + "\nPlaybackConsumption");

test("only measures continuous advancement at the actual playback rate; excludes seeks, stalls and pauses", () => {
  const monitor = new PlaybackConsumption("fixture");
  monitor.observe({ position: 40, clock: 0, date: Date.UTC(2026, 11, 29), rate: 2 });
  monitor.observe({ position: 42, clock: 1000, date: Date.UTC(2026, 11, 29), rate: 2 });
  monitor.observe({ position: 42, clock: 2000, date: Date.UTC(2026, 11, 29), rate: 2 });
  monitor.observe({ position: 80, clock: 3000, date: Date.UTC(2026, 11, 29), rate: 2 });
  monitor.discontinue();
  monitor.observe({ position: 80, clock: 5000, date: Date.UTC(2026, 11, 29), rate: 1 });
  monitor.observe({ position: 81, clock: 6000, date: Date.UTC(2026, 11, 29), rate: 1 });
  monitor.observe({ position: 101, clock: 26000, date: Date.UTC(2026, 11, 29), rate: 1 });
  assert.equal(monitor.payload(new Date(Date.UTC(2027, 0, 1))).months["2026-12-01"], 2000);
});

test("cumulative snapshots are independent and a UTC month boundary divides captured samples", () => {
  const monitor = new PlaybackConsumption("fixture");
  monitor.observe({ position: 0, clock: 0, date: Date.UTC(2026, 11, 31, 23, 59, 58), rate: 1 });
  monitor.observe({ position: 1, clock: 1000, date: Date.UTC(2026, 11, 31, 23, 59, 59), rate: 1 });
  const before = monitor.payload(new Date(Date.UTC(2027, 0, 1)));
  monitor.observe({ position: 2, clock: 2000, date: Date.UTC(2027, 0, 1), rate: 1 });
  monitor.observe({ position: 3, clock: 3000, date: Date.UTC(2027, 0, 1, 0, 0, 1), rate: 1 });
  assert.equal(before.months["2026-12-01"], 1000);
  assert.equal(monitor.payload(new Date(Date.UTC(2027, 0, 1))).months["2026-12-01"], 1000);
  assert.equal(monitor.payload(new Date(Date.UTC(2027, 0, 1))).months["2027-01-01"], 2000);
});

test("covered media ranges merge overlap, exclude seeks, and count speed-adjusted media time not wall clock", () => {
  const monitor = new PlaybackConsumption("fixture");
  const sample = (position, clock, rate = 2) => monitor.observe({ position, clock, rate, date: Date.UTC(2026, 11, 29) });
  sample(0, 0); sample(2, 1000); sample(4, 2000);
  monitor.discontinue();
  sample(80, 3000); sample(82, 4000);
  monitor.discontinue();
  sample(1, 5000); sample(3, 6000);
  const ranges = JSON.parse(JSON.stringify(monitor.coverage().ranges));
  assert.deepEqual(ranges, [[0, 4000], [80000, 82000]]);
  assert.equal(monitor.payload(new Date(Date.UTC(2027, 0, 1))).months["2026-12-01"], 4000);
});

test("a reload continues the same measured listening session; the reload gap is not coverage", () => {
  const now = new Date(Date.UTC(2026, 11, 29));
  const id = "a".repeat(32);
  const before = new PlaybackConsumption(id);
  for (let second = 0; second <= 40; second++) before.observe({ position: second, clock: second * 1000, date: now.getTime(), rate: 1 });
  const saved = before.checkpoint(now);
  const recovered = PlaybackConsumption.restore(JSON.parse(JSON.stringify(saved)), now);
  // A new document clock starts at zero. The first sample establishes a new
  // baseline, never claiming the time or distance during the reload itself.
  for (let second = 0; second <= 40; second++) recovered.observe({ position: 40 + second, clock: second * 1000, date: now.getTime(), rate: 1 });
  assert.equal(recovered.payload(now).id, id);
  assert.equal(recovered.payload(now).months["2026-12-01"], 80000);
  assert.deepEqual(JSON.parse(JSON.stringify(recovered.coverage().ranges)), [[0, 80000]]);
  assert.equal(saved.months["2026-12-01"], 40000);
});

test("malformed or impossible measured checkpoints are not restored", () => {
  const now = new Date(Date.UTC(2026, 11, 29));
  const id = "a".repeat(32);
  const valid = { id, months: { "2026-12-01": 2000 }, ranges: [[0, 2000]] };
  assert.ok(PlaybackConsumption.restore(valid, now));
  for (const invalid of [ { ...valid, id: "not-an-id" }, { ...valid, months: { "2026-09-01": 2000 } },
    { ...valid, months: { "2026-12-01": 1 } }, { ...valid, ranges: [[0, 90000]] },
    { ...valid, ranges: [[2000, 0]] }, { ...valid, ranges: [[0, Infinity]] }, { ...valid, months: { "2026-12-01": -1 } } ]) {
    assert.equal(PlaybackConsumption.restore(invalid, now), undefined);
  }
});
