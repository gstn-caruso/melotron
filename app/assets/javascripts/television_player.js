// Independent native live-TV playback: no local file, progress, transcoding,
// download, proxy or hidden stream lookup. A click is the only way to load.
class TelevisionPlayer {
  #lifecycle = new AbortController();
  #generation = 0;
  #active = false;
  #button;

  constructor(root) {
    this.root = root;
    this.video = root.querySelector("[data-tv-video]");
    this.panel = root.querySelector("[data-tv-player-panel]");
    this.status = root.querySelector("[data-tv-status]");
    this.title = root.querySelector("[data-tv-now]");
    const { signal } = this.#lifecycle;
    root.querySelectorAll("[data-tv-stream]").forEach((button) => {
      button.addEventListener("click", () => this.play(button), { signal });
    });
    root.querySelector("[data-tv-stop]").addEventListener("click", () => {
      this.stop();
      this.#button?.focus();
    }, { signal });
    this.video.addEventListener("error", () => {
      if (this.#active && this.video.error) this.#unavailable();
    }, { signal });
  }

  play(button) {
    this.stop();
    this.#button = button;
    if (!this.video.canPlayType(button.dataset.tvMime)) {
      this.#message(this.root.dataset.tvUnsupported);
      return;
    }

    this.#active = true;
    const generation = this.#generation;
    this.title.textContent = button.dataset.tvName;
    this.panel.hidden = false;
    this.video.hidden = false;
    this.video.src = button.dataset.tvStream;
    this.video.focus();
    const failed = () => {
      if (generation === this.#generation && !this.#lifecycle.signal.aborted) this.#unavailable();
    };
    try {
      Promise.resolve(this.video.play()).catch(failed);
    } catch {
      failed();
    }
  }

  stop() {
    this.#generation += 1;
    const active = this.#active;
    this.#active = false;
    if (active) {
      this.video.pause();
      this.video.removeAttribute("src");
      this.video.load();
    }
    this.panel.hidden = true;
    this.video.hidden = true;
    this.status.hidden = true;
  }

  #message(text) {
    this.status.textContent = text;
    this.status.hidden = false;
  }

  #unavailable() {
    this.stop();
    this.#message(this.root.dataset.tvError);
    this.#button?.focus();
  }

  disconnect() {
    this.stop();
    this.#lifecycle.abort();
  }
}
