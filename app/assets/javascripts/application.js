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
    const canScroll = row.scrollWidth - row.clientWidth >= 3;
    buttons.forEach((button) => { button.hidden = !canScroll; });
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
const focusable = 'a[href], button:not(:disabled), input:not(:disabled), select:not(:disabled), summary, [tabindex="0"]';
const remoteBackKeys = ["BrowserBack", "GoBack", "Back", "Escape"];
const singleLineInput = 'input:not([type]), input[type="text"], input[type="search"], input[type="email"], input[type="url"], input[type="tel"], input[type="password"]';

function visibleControl(element) {
  if (!element || element.closest("[hidden]") || !element.getClientRects().length) return false;

  const disclosure = element.closest("details:not([open])");
  return (!disclosure || disclosure.firstElementChild === element.closest("summary")) && getComputedStyle(element).visibility === "visible";
}

function focusControl(element) {
  element.focus({ preventScroll: true });
  element.scrollIntoView({ block: "nearest", inline: "nearest" });
}

function shelfTarget(active, row, direction) {
  const shelf = row.closest("[data-shelf]");
  const all = shelf.querySelector("[data-shelf-all]");
  const [horizontal, vertical] = direction;
  if (horizontal) {
    const cards = Array.from(row.querySelectorAll(".media-card"));
    const adjacent = cards[cards.indexOf(active) + horizontal];
    if (adjacent) return adjacent;
    if (horizontal > 0) return all || active;
    return;
  }

  const start = active.getBoundingClientRect();
  if (vertical < 0 && all) {
    const button = all.getBoundingClientRect();
    if (button.left < start.right && button.right > start.left) return all;
  }

  const shelves = Array.from(document.querySelectorAll("[data-shelf]"));
  const nextShelf = shelves[shelves.indexOf(shelf) + vertical];
  const nextRow = nextShelf?.querySelector("[data-shelf-row]");
  if (!nextRow) return;

  const bounds = nextRow.getBoundingClientRect();
  const column = start.left + start.width / 2;
  let closest;
  let closestDistance = Infinity;
  nextRow.querySelectorAll(".media-card").forEach((card) => {
    const rectangle = card.getBoundingClientRect();
    const center = rectangle.left + rectangle.width / 2;
    if (center < bounds.left || center > bounds.right) return;

    const distance = Math.abs(center - column);
    if (distance < closestDistance) {
      closest = card;
      closestDistance = distance;
    }
  });
  return closest;
}

function directionalTarget(active, direction) {
  const row = active.closest("[data-shelf-row]");
  const inShelf = row && shelfTarget(active, row, direction);
  if (inShelf) return inShelf;

  const grid = active.closest("[data-remote-grid]");
  if (grid && direction[0]) {
    const cards = Array.from(grid.querySelectorAll(".media-card"));
    const adjacent = cards[cards.indexOf(active) + direction[0]];
    if (adjacent && adjacent.offsetTop === active.offsetTop) return adjacent;
    if (direction[0] > 0) return active;
  }

  const start = active.getBoundingClientRect();
  const primaryCenter = direction[0] ? start.x + start.width / 2 : start.y + start.height / 2;
  const crossCenter = direction[0] ? start.y + start.height / 2 : start.x + start.width / 2;
  const sign = direction[0] || direction[1];
  let best;
  let bestScore = Infinity;

  const scope = active.closest("dialog[open]") || document;
  scope.querySelectorAll(focusable).forEach((element) => {
    if (element === active || element.getAttribute("tabindex") === "-1" || element.classList.contains("skip-link") || !visibleControl(element)) return;
    if (direction[0] && grid?.contains(element)) return;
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

function hasPreviousAppPage() {
  if (window.navigation) return window.navigation.canGoBack;

  return history.length > 1 && document.referrer.startsWith(`${location.origin}/`);
}

function remoteBack(event, active) {
  const overlay = document.querySelector('dialog[open], [aria-modal="true"]:not([hidden])') ||
    ("showPopover" in HTMLElement.prototype && document.querySelector(":popover-open"));
  if (document.fullscreenElement || document.webkitFullscreenElement || overlay) return;

  const disclosure = active?.closest("details[open]");
  const summary = disclosure?.firstElementChild;
  if (summary?.matches("summary")) {
    event.preventDefault();
    if (!event.repeat) {
      disclosure.open = false;
      focusControl(summary);
    }
    return;
  }

  if (hasPreviousAppPage()) {
    event.preventDefault();
    if (!event.repeat) history.back();
    return;
  }

  const fallback = Array.from(document.querySelectorAll("a[data-remote-return][href]")).find(visibleControl);
  if (fallback) {
    event.preventDefault();
    if (!event.repeat) fallback.click();
  }
}

window.addEventListener("pageshow", () => {
  const previous = document.getElementById(history.state?.remoteFocus || "");
  const anchor = document.getElementById(location.hash.slice(1));
  const initial = document.querySelector("[data-remote-focus]");
  const target = [previous, anchor, initial].find((element) => element?.matches(focusable) && visibleControl(element));
  if (target && (document.activeElement === document.body || target === previous || target === anchor)) focusControl(target);
});

document.addEventListener("click", (event) => {
  if (event.defaultPrevented || event.button !== 0 || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || !(event.target instanceof Element)) return;

  const link = event.target.closest("a[id][href]");
  if (!link || link.origin !== location.origin || link.hasAttribute("download") || (link.target && link.target !== "_self")) return;

  history.replaceState({ ...history.state, remoteFocus: link.id }, "");
});

document.addEventListener("keydown", (event) => {
  if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  const active = document.activeElement;
  const direction = directions[event.key];
  if (active?.matches(singleLineInput)) {
    if (remoteBackKeys.includes(event.key)) {
      event.preventDefault();
      if (!event.repeat) active.blur();
      return;
    }
    if (!direction?.[1]) return;
  } else if (active?.closest("input, select, textarea, video, audio, [contenteditable]")) {
    return;
  }

  if (remoteBackKeys.includes(event.key)) {
    remoteBack(event, active);
    return;
  }

  if ((event.key === "Select" || event.key === "OK") && active?.matches("a[href], button:not(:disabled), summary")) {
    event.preventDefault();
    if (!event.repeat) active.click();
    return;
  }

  if (event.key === "/") {
    const search = document.getElementById("catalog-search");
    if (search) {
      event.preventDefault();
      search.focus();
    }
    return;
  }

  if (!direction) return;
  const target = active === document.body
    ? document.querySelector("[data-remote-focus]") || document.querySelector(".profile-choice, .hero-actions a, .media-card, .nav-link.is-active, .auth-form input:not([type=hidden]), .playback-header a")
    : directionalTarget(active, direction);
  if (!visibleControl(target)) return;

  event.preventDefault();
  if (target !== active) focusControl(target);
});

document.querySelectorAll("[data-long-submit]").forEach((form) => {
  form.addEventListener("submit", () => {
    const button = form.querySelector("button");
    button.textContent = form.dataset.longSubmit;
    button.setAttribute("aria-busy", "true");
    button.disabled = true;
  });
});

function showMediaMetadata({ title, artist, album, cover }) {
  if (!navigator.mediaSession || !("MediaMetadata" in window)) return;
  navigator.mediaSession.metadata = new MediaMetadata({
    title, artist, album,
    artwork: cover && !cover.hidden && cover.naturalWidth > 0 ? [{ src: cover.src }] : []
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
  const albumView = document.querySelector("[data-album-player]");
  const videoControls = document.querySelector("[data-video-controls]");
  if (videoControls) {
    const toggle = videoControls.querySelector("[data-video-toggle]");
    const playLabel = toggle.querySelector("[data-video-play]");
    const pauseLabel = toggle.querySelector("[data-video-pause]");
    const seekButtons = videoControls.querySelectorAll("[data-video-seek]");
    const canSeek = () => Number.isFinite(player.duration) && player.duration > 0;
    const updateControls = () => {
      playLabel.hidden = !player.paused;
      pauseLabel.hidden = player.paused;
      seekButtons.forEach((button) => { button.disabled = !canSeek(); });
    };
    const playVideo = () => player.play().catch(updateControls);
    const togglePlayback = () => {
      if (player.paused) playVideo();
      else player.pause();
    };
    const seek = (seconds) => {
      if (canSeek()) player.currentTime = Math.max(0, Math.min(player.duration, player.currentTime + seconds));
    };

    toggle.addEventListener("click", togglePlayback);
    seekButtons.forEach((button) => {
      button.addEventListener("click", () => seek(Number(button.dataset.videoSeek)));
    });
    ["play", "pause", "ended", "durationchange", "emptied"].forEach((event) => {
      player.addEventListener(event, updateControls);
    });

    const mediaActions = {
      MediaPlayPause: togglePlayback,
      MediaPlay: playVideo,
      MediaPause: () => player.pause(),
      MediaRewind: () => seek(-10),
      MediaFastForward: () => seek(10)
    };
    document.addEventListener("keydown", (event) => {
      if (event.defaultPrevented || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
      if (!Object.hasOwn(mediaActions, event.key)) return;

      event.preventDefault();
      if (event.key !== "MediaPlayPause" || !event.repeat) mediaActions[event.key]();
    });
    updateControls();
    videoControls.hidden = false;
  }
  const resumePlayback = () => {
    const resume = Number(player.dataset.resume);
    if (resume > 0 && resume < player.duration - 5) player.currentTime = resume;
  };
  player.addEventListener("loadedmetadata", resumePlayback);
  if (player.readyState > 0) resumePlayback();

  function saveProgress(force = false, immediate = false) {
    const url = player.dataset.progressUrl;
    if (!url || (albumView && player.currentSrc !== player.src)) return;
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
  if (player.error) showPlaybackError();

  if (albumView) {
    initializeAlbumPlayer(albumView, player, (track) => {
      saveProgress(true);
      lastWrite = 0;
      lastPosition = undefined;
      lastCompleted = undefined;
      player.dataset.progressUrl = track.progressUrl;
      player.dataset.resume = track.resume || "";
      player.src = track.streamUrl;
    });
  }

  const audioView = document.querySelector("[data-audio-view]");
  if (audioView) {
    const heading = audioView.querySelector("[data-audio-title]");
    const artist = audioView.querySelector("[data-audio-artist]");
    const cover = audioView.querySelector("[data-audio-cover]");
    const updateMetadata = () => showMediaMetadata({ title: heading.textContent, artist: artist.textContent, cover });
    cover.addEventListener("load", updateMetadata);
    updateMetadata();
  }
}
