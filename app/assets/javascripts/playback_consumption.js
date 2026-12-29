class PlaybackConsumption {
  #id;
  #previous;
  #months = {};

  constructor(id) { this.#id = id; }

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

    this.#months[month] = (this.#months[month] || 0) + milliseconds;
    Object.keys(this.#months).sort().slice(0, -2).forEach((key) => delete this.#months[key]);
  }

  payload(current = new Date()) {
    const previous = new Date(Date.UTC(current.getUTCFullYear(), current.getUTCMonth() - 1, 1));
    const allowed = [current, previous].map((date) => date.toISOString().slice(0, 7) + "-01");
    return { id: this.#id, months: Object.fromEntries(Object.entries(this.#months).filter(([month]) => allowed.includes(month))) };
  }
}
