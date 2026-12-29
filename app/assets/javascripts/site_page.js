function initializeShelf(shelf, observer, signal) {
  const row = shelf.querySelector("[data-shelf-row]");
  const buttons = Array.from(shelf.querySelectorAll("[data-scroll]"));
  const update = () => {
    const canScroll = row.scrollWidth - row.clientWidth >= 3;
    buttons.forEach((button) => { button.hidden = !canScroll; });
    buttons[0].disabled = row.scrollLeft < 3;
    buttons[1].disabled = row.scrollLeft + row.clientWidth >= row.scrollWidth - 3;
  };
  buttons.forEach((button) => {
    button.addEventListener("click", () => {
      row.scrollBy({ left: Number(button.dataset.scroll) * row.clientWidth * 0.85, behavior: reducedMotion ? "instant" : "smooth" });
    }, { signal });
  });
  row.addEventListener("scroll", update, { passive: true, signal });
  if (observer) observer.observe(row);
  update();
  return update;
}

class SitePage {
  #lifecycle = new AbortController();
  #shelfObserver;
  #shelfUpdates = new Map();
  #shelfBindings = new Map();
  #leaveVideo;

  constructor(element, { music, autoplay, installation }) {
    this.element = element;
    const { signal } = this.#lifecycle;

    this.#shelfObserver = "ResizeObserver" in window
      ? new ResizeObserver((entries) => entries.forEach(({ target }) => this.#shelfUpdates.get(target)?.()))
      : null;
    element.querySelectorAll("[data-shelf]").forEach((shelf) => this.refreshShelf(shelf));
    element.querySelectorAll("[data-hide-on-error]").forEach((image) => {
      const hide = () => { image.hidden = true; };
      image.addEventListener("error", hide, { once: true, signal });
      if (image.complete && image.naturalWidth === 0) hide();
    });
    const install = element.querySelector("[data-install]");
    if (install) install.hidden = !installation;

    const video = element.querySelector("[data-video-view]");
    music?.showPage(element.querySelector("[data-album-player]"), { video: Boolean(video), autoplay, signal });
    if (video) this.#leaveVideo = this.#connectVideo(video, autoplay, signal);
  }

  refreshShelf(shelf) {
    if (!shelf || this.#lifecycle.signal.aborted) return;
    const row = shelf.querySelector("[data-shelf-row]");
    if (!row) return;
    const key = shelf.id || shelf;
    const previous = this.#shelfBindings.get(key);
    if (previous) {
      previous.controller.abort();
      this.#shelfObserver?.unobserve(previous.row);
      this.#shelfUpdates.delete(previous.row);
    }
    const controller = new AbortController();
    this.#shelfBindings.set(key, { row, controller });
    this.#shelfUpdates.set(row, initializeShelf(shelf, this.#shelfObserver, controller.signal));
  }

  #connectVideo(video, autoplay, signal) {
    const player = video.querySelector("video");
    const progress = trackPlaybackProgress(player, {
      feedback: video.querySelector("[data-player-error]"),
      loading: video.querySelector("[data-player-loading]"),
      signal
    });
    const disposeVideo = initializeVideoPlayer(video, player, progress, signal);
    const nextFavorite = video.querySelector("[data-favorites-next]");
    if (nextFavorite) player.addEventListener("ended", () => nextFavorite.click(), { signal });
    progress.playback.load(player.dataset.playbackUrl, {
      position: Number(player.dataset.resume) || 0,
      autoplay,
      originalUrl: player.getAttribute("src")
    });
    return () => {
      progress.save();
      player.pause();
      disposeVideo();
    };
  }

  disconnect() {
    if (this.#lifecycle.signal.aborted) return;

    this.#leaveVideo?.();
    this.#lifecycle.abort();
    this.#shelfBindings.forEach(({ controller }) => controller.abort());
    this.#shelfBindings.clear();
    this.#shelfUpdates.clear();
    this.#shelfObserver?.disconnect();
  }
}
