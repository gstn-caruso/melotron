class PlaybackConsumption {
  #id;
  #previous;
  #months = {};
  #ranges = [];

  constructor(id) { this.#id = id; }

  // Restore only accumulated observations, never the previous clock sample:
  // a document reload is a discontinuity, not evidence of played media.
  checkpoint(current = new Date()) {
    return { ...this.payload(current), ranges: this.coverage().ranges };
  }

  static restore(checkpoint, current = new Date()) {
    if (!checkpoint || typeof checkpoint.id !== "string" || !/^[0-9a-f]{32}$/.test(checkpoint.id) ||
        !checkpoint.months || typeof checkpoint.months !== "object" || Array.isArray(checkpoint.months) ||
        !Array.isArray(checkpoint.ranges) || checkpoint.ranges.length > 128) return;
    const monthStart = new Date(Date.UTC(current.getUTCFullYear(), current.getUTCMonth(), 1));
    const previousStart = new Date(Date.UTC(current.getUTCFullYear(), current.getUTCMonth() - 1, 1));
    const followingStart = new Date(Date.UTC(current.getUTCFullYear(), current.getUTCMonth() + 1, 1));
    const limits = { [monthStart.toISOString().slice(0, 10)]: followingStart - monthStart,
      [previousStart.toISOString().slice(0, 10)]: monthStart - previousStart };
    const entries = Object.entries(checkpoint.months);
    if (entries.length > 2 || entries.some(([month, ms]) => !Object.hasOwn(limits, month) || !Number.isSafeInteger(ms) || ms <= 0 || ms > limits[month])) return;
    const maximum = 30 * 24 * 60 * 60 * 1000;
    if (checkpoint.ranges.some((range) => !Array.isArray(range) || range.length !== 2 ||
        !range.every((point) => Number.isSafeInteger(point) && point >= 0 && point <= maximum) || range[0] >= range[1])) return;
    const consumption = new PlaybackConsumption(checkpoint.id);
    consumption.#months = Object.fromEntries(entries);
    checkpoint.ranges.forEach(([start, end]) => consumption.#cover(start, end));
    const measured = entries.reduce((sum, [, ms]) => sum + ms, 0);
    const covered = consumption.#ranges.reduce((sum, [start, end]) => sum + end - start, 0);
    const tolerance = Math.max(Math.floor(measured / 20), Math.min(500, Math.floor(measured / 2)));
    if (covered > measured * 2 + tolerance) return;
    return consumption;
  }

  discontinue() { this.#previous = undefined; }

  observe(sample) {
    const previous = this.#previous;
    this.#previous = sample;
    if (!previous || sample.rate !== previous.rate || !(sample.rate > 0)) return;

    const elapsed = sample.clock - previous.clock;
    const advanced = sample.position - previous.position;
    // Missing or throttled samples and seek jumps are not evidence of continuous playback.
    if (!(elapsed > 0 && elapsed <= 2000 && advanced > 0 && advanced <= elapsed / 1000 * sample.rate + 0.25)) return;

    const month = new Date(sample.date).toISOString().slice(0, 7) + "-01";
    const milliseconds = Math.floor(Math.min(elapsed, advanced / sample.rate * 1000));
    if (!milliseconds) return;
    const start = Math.round(previous.position * 1000);
    const end = Math.round(sample.position * 1000);
    if (start >= 0 && end > start) this.#cover(start, end);

    this.#months[month] = (this.#months[month] || 0) + milliseconds;
    Object.keys(this.#months).sort().slice(0, -2).forEach((key) => delete this.#months[key]);
  }

  #cover(start, end) {
    const union = [];
    [...this.#ranges, [start, end]].sort((a,b) => a[0] - b[0]).forEach(([first,last]) => {
      const prior = union[union.length - 1];
      if (prior && first <= prior[1]) prior[1] = Math.max(prior[1], last);
      else union.push([first,last]);
    });
    this.#ranges = union.sort((a,b) => (b[1]-b[0]) - (a[1]-a[0]) || a[0]-b[0]).slice(0,128).sort((a,b) => a[0]-b[0]);
  }

  coverage() {
    return { id: this.#id, ranges: this.#ranges.map(range => [...range]) };
  }

  payload(current = new Date()) {
    const previous = new Date(Date.UTC(current.getUTCFullYear(), current.getUTCMonth() - 1, 1));
    const allowed = [current, previous].map((date) => date.toISOString().slice(0, 7) + "-01");
    return { id: this.#id, months: Object.fromEntries(Object.entries(this.#months).filter(([month]) => allowed.includes(month))) };
  }
}
