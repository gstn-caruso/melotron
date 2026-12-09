const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
const csrfToken = document.querySelector('meta[name="csrf-token"]')?.content;

if ("serviceWorker" in navigator && window.isSecureContext) {
  navigator.serviceWorker.register("/service-worker.js").catch(() => {});
}

const installButtons = document.querySelectorAll("[data-install]");
if (installButtons.length) {
  let installation;
  window.addEventListener("beforeinstallprompt", (event) => {
    event.preventDefault();
    installation = event;
    installButtons.forEach((button) => { button.hidden = false; });
  });
  installButtons.forEach((button) => {
    button.addEventListener("click", async () => {
      if (!installation) return;
      await installation.prompt();
      installation = null;
      installButtons.forEach((control) => { control.hidden = true; });
    });
  });
}

document.querySelectorAll("[data-hide-on-error]").forEach((image) => {
  const hide = () => { image.hidden = true; };
  image.addEventListener("error", hide, { once: true });
  if (image.complete && image.naturalWidth === 0) hide();
});

document.querySelectorAll("[data-shelf]").forEach((shelf) => {
  const row = shelf.querySelector("[data-shelf-row]");
  const buttons = Array.from(shelf.querySelectorAll("[data-scroll]"));
  const update = () => {
    buttons[0].disabled = row.scrollLeft < 3;
    buttons[1].disabled = row.scrollLeft + row.clientWidth >= row.scrollWidth - 3;
  };
  buttons.forEach((button) => {
    button.addEventListener("click", () => {
      row.scrollBy({ left: Number(button.dataset.scroll) * row.clientWidth * 0.85, behavior: reducedMotion ? "instant" : "smooth" });
    });
  });
  row.addEventListener("scroll", update, { passive: true });
  if ("ResizeObserver" in window) new ResizeObserver(update).observe(row);
  update();
});

const directions = { ArrowLeft: [-1, 0], ArrowUp: [0, -1], ArrowRight: [1, 0], ArrowDown: [0, 1] };
const focusable = 'a[href], button:not(:disabled), input:not(:disabled), select:not(:disabled), [tabindex="0"]';

function visibleControl(element) {
  return element && !element.closest("[hidden]") && element.getClientRects().length > 0;
}

function directionalTarget(active, direction) {
  const row = active.closest("[data-shelf-row]");
  if (row && direction[0]) {
    const cards = Array.from(row.querySelectorAll(".media-card"));
    const adjacent = cards[cards.indexOf(active) + direction[0]];
    if (adjacent) return adjacent;
  }

  const start = active.getBoundingClientRect();
  const primaryCenter = direction[0] ? start.x + start.width / 2 : start.y + start.height / 2;
  const crossCenter = direction[0] ? start.y + start.height / 2 : start.x + start.width / 2;
  const sign = direction[0] || direction[1];
  let best;
  let bestScore = Infinity;

  document.querySelectorAll(focusable).forEach((element) => {
    if (element === active || element.classList.contains("skip-link") || !visibleControl(element)) return;
    const rectangle = element.getBoundingClientRect();
    const shelf = element.closest("[data-shelf-row]");
    if (shelf) {
      const bounds = shelf.getBoundingClientRect();
      if (rectangle.right < bounds.left || rectangle.left > bounds.right) return;
    }

    const primary = direction[0] ? rectangle.x + rectangle.width / 2 : rectangle.y + rectangle.height / 2;
    const cross = direction[0] ? rectangle.y + rectangle.height / 2 : rectangle.x + rectangle.width / 2;
    const distance = (primary - primaryCenter) * sign;
    if (distance <= 5) return;

    const overlap = direction[0]
      ? Math.min(rectangle.bottom, start.bottom) - Math.max(rectangle.top, start.top)
      : Math.min(rectangle.right, start.right) - Math.max(rectangle.left, start.left);
    const score = distance + Math.abs(cross - crossCenter) * (overlap >= 0 ? 0.4 : 2.8);
    if (score < bestScore) {
      best = element;
      bestScore = score;
    }
  });
  return best;
}

document.addEventListener("keydown", (event) => {
  if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  const active = document.activeElement;
  if (active?.matches("input, select, textarea, video, audio, [contenteditable]")) return;

  if (event.key === "/") {
    const search = document.getElementById("catalog-search");
    if (search) {
      event.preventDefault();
      search.focus();
    }
    return;
  }

  const direction = directions[event.key];
  if (!direction) return;
  const target = active === document.body
    ? document.querySelector(".profile-choice, .hero-actions a, .media-card, .nav-link.is-active, .auth-form input:not([type=hidden]), .playback-header a")
    : directionalTarget(active, direction);
  if (!visibleControl(target)) return;

  event.preventDefault();
  target.focus({ preventScroll: true });
  target.scrollIntoView({ block: "nearest", inline: "nearest", behavior: reducedMotion ? "instant" : "smooth" });
});

document.querySelectorAll("[data-long-submit]").forEach((form) => {
  form.addEventListener("submit", () => {
    const button = form.querySelector("button");
    button.textContent = form.dataset.longSubmit;
    button.disabled = true;
  });
});

const prepare = document.querySelector("[data-prepare]");
if (prepare) {
  const form = prepare.querySelector("[data-prepare-form]");
  const message = prepare.querySelector("[data-prepare-message]");
  const button = form.querySelector("button");
  const delay = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

  form.addEventListener("submit", async (event) => {
    event.preventDefault();
    button.disabled = true;
    message.textContent = prepare.dataset.preparing;
    try {
      const queued = await fetch(form.action, { method: "POST", headers: { "Accept": "application/json", "X-CSRF-Token": csrfToken } });
      if (!queued.ok) throw new Error("Queue");
      for (let attempt = 0; attempt < 450; attempt += 1) {
        await delay(4000);
        const response = await fetch(prepare.dataset.statusUrl, { headers: { "Accept": "application/json" } });
        if (!response.ok) throw new Error("Status");
        const { status } = await response.json();
        if (status === "ready") {
          location.reload();
          return;
        }
        if (status === "failed") throw new Error("Conversion");
      }
      message.textContent = prepare.dataset.waiting;
    } catch {
      message.textContent = prepare.dataset.failed;
    } finally {
      button.disabled = false;
    }
  });
}

const player = document.querySelector("[data-player]");
if (player) {
  let lastWrite = 0;
  let lastPosition;
  let lastCompleted;
  let queued = Promise.resolve();
  const feedback = document.querySelector("[data-player-error]");
  const afterPlayback = document.querySelector("[data-after-playback]");
  const resumePlayback = () => {
    const resume = Number(player.dataset.resume);
    if (resume > 0 && resume < player.duration - 5) player.currentTime = resume;
  };
  player.addEventListener("loadedmetadata", resumePlayback);
  if (player.readyState > 0) resumePlayback();

  function saveProgress(force = false, immediate = false) {
    if (!Number.isFinite(player.currentTime) || !Number.isFinite(player.duration)) return;
    if (!force && Date.now() - lastWrite < 10000) return;
    if (lastPosition === player.currentTime && lastCompleted === player.ended) return queued;

    lastWrite = Date.now();
    lastPosition = player.currentTime;
    lastCompleted = player.ended;
    const options = {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken },
      body: JSON.stringify({ position: player.currentTime, duration: player.duration, completed: player.ended }),
      keepalive: true
    };
    const url = player.dataset.progressUrl;
    const persist = () => fetch(url, options).catch(() => {});
    if (immediate) {
      return persist();
    } else {
      queued = queued.then(persist);
      return queued;
    }
  }

  player.addEventListener("timeupdate", () => { if (!player.paused && player.currentTime > 0) saveProgress(); });
  player.addEventListener("pause", () => saveProgress(true));
  player.addEventListener("ended", async () => {
    const saved = await saveProgress(true);
    if (saved?.ok && afterPlayback) afterPlayback.hidden = false;
  });
  window.addEventListener("pagehide", () => { if (player.currentTime > 0) saveProgress(true, true); });
  const showPlaybackError = () => {
    if (feedback) feedback.hidden = false;
  };
  player.addEventListener("error", showPlaybackError);
  player.querySelector("source")?.addEventListener("error", showPlaybackError);

  const audioView = document.querySelector("[data-audio-view]");
  if (audioView) {
    const tracks = Array.from(audioView.querySelectorAll("[data-audio-track]"));
    const heading = audioView.querySelector("[data-audio-title]");
    const artist = audioView.querySelector("[data-audio-artist]");
    const album = audioView.querySelector("[data-audio-album]");
    const cover = audioView.querySelector("[data-audio-cover]");
    const details = audioView.querySelector("[data-audio-details]");
    const adapt = audioView.querySelector("[data-adapt-link]");
    const skipControls = audioView.querySelector(".audio-skip");
    const skipButtons = Array.from(audioView.querySelectorAll("[data-audio-step]"));
    const mediaSession = navigator.mediaSession;
    let current = tracks.findIndex((track) => track.hasAttribute("aria-current"));

    function updateSkipButtons() {
      skipButtons.forEach((button) => { button.disabled = !tracks[current + Number(button.dataset.audioStep)]; });
    }

    function showTrackMetadata() {
      if (!mediaSession || !("MediaMetadata" in window)) return;
      mediaSession.metadata = new MediaMetadata({
        title: heading.textContent,
        artist: artist.textContent,
        album: album?.textContent,
        artwork: cover.hidden ? [] : [{ src: cover.src }]
      });
    }

    function selectTrack(index) {
      const track = tracks[index];
      if (!track) return;
      if (!track.dataset.streamUrl) {
        location.assign(track.href);
        return;
      }
      if (index === current && !player.ended) {
        player.play().catch(() => {});
        return;
      }

      saveProgress(true);
      tracks[current]?.removeAttribute("aria-current");
      current = index;
      track.setAttribute("aria-current", "true");
      updateSkipButtons();
      lastWrite = 0;
      lastPosition = undefined;
      lastCompleted = undefined;
      heading.textContent = track.dataset.title;
      artist.textContent = track.dataset.artist || "";
      details.href = track.dataset.detailsUrl;
      if (adapt) {
        adapt.hidden = false;
        adapt.href = track.dataset.adaptUrl;
      }
      if (feedback) feedback.hidden = true;
      player.dataset.progressUrl = track.dataset.progressUrl;
      player.dataset.resume = track.dataset.resume || "";
      history.replaceState(null, "", track.href);
      document.title = `${track.dataset.title} · Melotron`;
      player.src = track.dataset.streamUrl;
      showTrackMetadata();
      player.play().catch(() => {});
    }

    tracks.forEach((track, index) => track.addEventListener("click", (event) => {
      if (event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey) return;
      event.preventDefault();
      selectTrack(index);
    }));
    player.addEventListener("ended", () => selectTrack(current + 1));
    if (skipControls) {
      skipControls.hidden = false;
      skipButtons.forEach((button) => {
        button.addEventListener("click", () => selectTrack(current + Number(button.dataset.audioStep)));
      });
      updateSkipButtons();
    }
    showTrackMetadata();
    if (mediaSession && tracks.length > 1) {
      mediaSession.setActionHandler("previoustrack", () => selectTrack(current - 1));
      mediaSession.setActionHandler("nexttrack", () => selectTrack(current + 1));
    }
  }
}
