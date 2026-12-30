class ProgressDelivery {
  #send;
  #clock;
  #nextStamp;
  #latest;
  #lastAttempt = -Infinity;
  #queued = Promise.resolve();

  constructor({ send, clock = Date.now, nextStamp }) {
    this.#send = send;
    this.#clock = clock;
    this.#nextStamp = nextStamp;
  }

  reset() {
    this.#latest = undefined;
    this.#lastAttempt = -Infinity;
  }

  save(values, { force = false, immediate = false } = {}) {
    if (!force && this.#clock() - this.#lastAttempt < 10000) return;

    const previous = this.#latest?.snapshot;
    const unchanged = previous && ["url", "position", "duration", "completed", "playback_id", "progress_revision"]
      .every((key) => previous[key] === values[key]) &&
      JSON.stringify(previous.playback_consumption) === JSON.stringify(values.playback_consumption) &&
      JSON.stringify(previous.playback_coverage) === JSON.stringify(values.playback_coverage);
    if (!unchanged) {
      this.#latest = { snapshot: Object.freeze({ ...values, ...this.#nextStamp() }), confirmed: false, pending: 0 };
    }
    const attempt = this.#latest;
    if (attempt.confirmed || (attempt.pending && !immediate)) return this.#queued;

    this.#lastAttempt = this.#clock();
    attempt.pending++;
    const persist = async () => {
      try {
        if (!attempt.confirmed && await this.#send(attempt.snapshot)) attempt.confirmed = true;
      } catch {
        // A network error is not an acknowledgement. The next observation can retry.
      } finally {
        attempt.pending--;
      }
    };

    if (immediate) return persist();

    this.#queued = this.#queued.then(persist);
    return this.#queued;
  }
}

function randomPlaybackId() {
  const words = crypto.getRandomValues(new Uint32Array(4));
  return Array.from(words, (word) => word.toString(16).padStart(8, "0")).join("");
}

function progressStamps() {
  const key = "melotron.progress-session";
  let session = randomPlaybackId();
  let sequence = 0;
  try {
    const stored = JSON.parse(sessionStorage.getItem(key));
    if (stored && /^[0-9a-f]{32}$/.test(stored.session) && Number.isSafeInteger(stored.sequence)) {
      session = stored.session;
      sequence = stored.sequence;
    }
  } catch {
    // Progress still works in browsers where session storage is unavailable.
  }

  return () => {
    sequence = Math.max(sequence + 1, Math.floor((performance.timeOrigin + performance.now()) * 1000));
    try {
      sessionStorage.setItem(key, JSON.stringify({ session, sequence }));
    } catch {
      // The in-memory session retains ordering until the page is closed.
    }
    return { progress_session: session, progress_sequence: sequence };
  };
}
