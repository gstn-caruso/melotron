// Independent native live-TV playback: no local file, progress, transcoding,
// download, proxy or hidden stream lookup. A click is the only way to load.
class TelevisionPlayer {
  #lifecycle = new AbortController();
  #generation = 0;
  #active = false;
  #button;
  #iframe;

  constructor(root) {
    this.root = root;
    this.video = root.querySelector("[data-tv-video]");
    this.panel = root.querySelector("[data-tv-player-panel]");
    this.embedSlot = root.querySelector("[data-tv-embed-slot]");
    this.status = root.querySelector("[data-tv-status]");
    this.title = root.querySelector("[data-tv-now]");
    const { signal } = this.#lifecycle;
    root.ownerDocument.defaultView.addEventListener("pagehide", () => this.stop(), { signal });
    root.querySelectorAll("[data-tv-stream], [data-tv-embed]").forEach((button) => {
      button.addEventListener("click", () => this.play(button), { signal });
    });
    this.stopButton = root.querySelector("[data-tv-stop]");
    this.stopButton.addEventListener("click", () => {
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
    if (button.dataset.tvEmbed) {
      this.#embed(button);
      return;
    }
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
    this.stopButton.focus();
    const failed = () => {
      if (generation === this.#generation && !this.#lifecycle.signal.aborted) this.#unavailable();
    };
    try {
      Promise.resolve(this.video.play()).catch(failed);
    } catch {
      failed();
    }
  }

  #embed(button) {
    const id = button.dataset.tvEmbed;
    const provider = button.dataset.tvProvider || "youtube";
    const official = { camara: "https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html", tvbrasil: "https://aovivo.ebc.com.br/embed-tvbrasil.html" };
    const source = provider === "youtube" && id.length === 11 && /^[A-Za-z0-9_-]{11}$/.test(id)
      ? `https://www.youtube.com/embed/${id}?autoplay=1&playsinline=1`
      : provider === id && Object.hasOwn(official, id) ? official[id] : null;
    if (!source) {
      this.#message(this.root.dataset.tvError);
      return;
    }
    const frame = this.root.ownerDocument.createElement("iframe");
    frame.setAttribute("sandbox", "allow-scripts allow-same-origin allow-presentation");
    frame.setAttribute("allow", "autoplay; fullscreen; picture-in-picture");
    frame.setAttribute("allowfullscreen", "");
    frame.setAttribute("tabindex", "0");
    // YouTube requires the embedding origin; never forward the full page URL.
    frame.setAttribute("referrerpolicy", "strict-origin-when-cross-origin");
    frame.title = button.dataset.tvName;
    frame.src = source;
    this.#iframe = frame;
    this.title.textContent = button.dataset.tvName;
    this.panel.hidden = false;
    this.embedSlot.hidden = false;
    this.embedSlot.append(frame);
    this.stopButton.focus();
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
    this.#iframe?.remove();
    this.#iframe = undefined;
    this.embedSlot.hidden = true;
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
