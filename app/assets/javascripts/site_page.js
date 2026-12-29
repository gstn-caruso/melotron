class SitePage {
  #lifecycle = new AbortController();
  #leaveVideo;

  constructor(element, { music, autoplay, installation }) {
    this.element = element;
    const { signal } = this.#lifecycle;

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
  }
}
