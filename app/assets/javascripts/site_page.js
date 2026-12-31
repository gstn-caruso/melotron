class SitePage {
  #lifecycle = new AbortController();
  #leaveVideo;
  #television;

  constructor(element, { music, autoplay, installation }) {
    this.element = element;
    const { signal } = this.#lifecycle;

    element.querySelectorAll("[data-hide-on-error]").forEach((image) => {
      if (image.dataset?.designedCover) {
        this.#connectDesignedCover(image, signal);
        return;
      }
      const hide = () => { image.hidden = true; };
      image.addEventListener("error", hide, { once: true, signal });
      if (image.complete && image.naturalWidth === 0) hide();
    });
    const install = element.querySelector("[data-install]");
    if (install) install.hidden = !installation;

    const video = element.querySelector("[data-video-view]");
    const television = element.querySelector("[data-tv-player]");
    music?.showPage(element.querySelector("[data-album-player]"), { video: Boolean(video || television), autoplay, signal });
    if (television) this.#television = new TelevisionPlayer(television);
    if (video) this.#leaveVideo = this.#connectVideo(video, autoplay, signal);
  }

  #connectDesignedCover(image, signal) {
    const button = image.closest("[data-work-design]")?.querySelector("[data-cover-original]");
    const designed = image.dataset.designedCover;
    const fallback = image.dataset.coverFallback;
    let showingOriginal = false;
    let originalUnavailable = false;
    let fallbackAttempted = false;

    const showDesigned = () => {
      showingOriginal = false;
      image.src = designed;
      button.textContent = originalUnavailable ? button.dataset.unavailableLabel : button.dataset.originalLabel;
      button.setAttribute("aria-pressed", "false");
    };
    const recover = () => {
      if (showingOriginal) {
        originalUnavailable = true;
        button.setAttribute("aria-disabled", "true");
        showDesigned();
      } else if (fallback && !fallbackAttempted) {
        fallbackAttempted = true;
        if (button) button.hidden = true;
        image.src = fallback;
      } else {
        image.hidden = true;
        if (button) button.hidden = true;
      }
    };
    image.addEventListener("error", recover, { signal });
    // Turbo may restore a cached page after the reader viewed its original.
    // Reset to the persisted design rather than treating that original as Sol's.
    image.hidden = false;
    if (image.getAttribute("src") !== designed) image.src = designed;
    if (button) {
      button.hidden = false;
      button.textContent = button.dataset.originalLabel;
      button.setAttribute("aria-disabled", "false");
      button.setAttribute("aria-pressed", "false");
      button.addEventListener("click", () => {
        if (originalUnavailable || fallbackAttempted) return;
        if (showingOriginal) {
          showDesigned();
        } else {
          showingOriginal = true;
          image.src = button.dataset.coverOriginal;
          button.textContent = button.dataset.designedLabel;
          button.setAttribute("aria-pressed", "true");
        }
      }, { signal });
    }
    if (image.complete && image.naturalWidth === 0) recover();
  }

  #connectVideo(video, autoplay, signal) {
    const player = video.querySelector("video");
    const progress = trackPlaybackProgress(player, {
      feedback: video.querySelector("[data-player-error]"),
      loading: video.querySelector("[data-player-loading]"),
      seekFrame: video.querySelector("[data-video-seek-frame]"),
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
    this.#television?.disconnect();
    this.#lifecycle.abort();
  }
}
