const reducedMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
function csrfToken() {
  return document.querySelector('meta[name="csrf-token"]')?.content || "";
}

if ("serviceWorker" in navigator && window.isSecureContext) {
  navigator.serviceWorker.register("/service-worker.js").catch(() => {});
}

let installation;
window.addEventListener("beforeinstallprompt", (event) => {
  event.preventDefault();
  installation = event;
  const button = document.querySelector("[data-install]");
  if (button) button.hidden = false;
});

document.addEventListener("click", async (event) => {
  if (!event.target.closest?.("[data-install]") || !installation) return;
  const prompt = installation;
  installation = null;
  await prompt.prompt();
  const button = document.querySelector("[data-install]");
  if (button) button.hidden = true;
});

function initializeShelf(shelf, observer) {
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
  if (observer) observer.observe(row);
  update();
  return update;
}

const directions = { ArrowLeft: [-1, 0], ArrowUp: [0, -1], ArrowRight: [1, 0], ArrowDown: [0, 1] };
const focusable = 'a[href], button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled), summary, [tabindex="0"]';
const remoteBackKeys = ["BrowserBack", "GoBack", "Back", "Escape"];
const singleLineInput = 'input:not([type]), input[type="text"], input[type="search"], input[type="email"], input[type="url"], input[type="tel"], input[type="password"]';

function visibleControl(element) {
  if (!element || element.closest("[hidden], [inert]") || !element.getClientRects().length) return false;

  const disclosure = element.closest("details:not([open])");
  return (!disclosure || disclosure.firstElementChild === element.closest("summary")) && getComputedStyle(element).visibility === "visible";
}

function focusControl(element) {
  element.focus({ preventScroll: true });
  const nav = element.closest(".main-nav");
  if (nav) {
    const area = nav.getBoundingClientRect();
    const link = element.getBoundingClientRect();
    if (link.left < area.left || link.right > area.right) {
      element.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
  } else {
    element.scrollIntoView({ block: "nearest", inline: "nearest" });
  }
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
  const navigation = active.closest(".topbar");
  if (navigation) {
    if (direction[0] < 0) return active.previousElementSibling || active;
    if (direction[0] > 0) return active.nextElementSibling || active;
    if (direction[1] < 0) return active;
  }
  const navigationBottom = navigation?.getBoundingClientRect().bottom;
  const card = active.closest(".media-card-shell")?.querySelector(".media-card");
  if (card && active.matches(".favorite-button") && direction[0] < 0) return card;

  const row = active.closest("[data-shelf-row]");
  const inShelf = row && shelfTarget(card || active, row, direction);
  if (inShelf) return inShelf;

  const grid = active.closest("[data-remote-grid]");
  if (grid && direction[0]) {
    const cards = Array.from(grid.querySelectorAll(".media-card"));
    const adjacent = cards[cards.indexOf(card || active) + direction[0]];
    if (adjacent && adjacent.getBoundingClientRect().top === (card || active).getBoundingClientRect().top) return adjacent;
    if (direction[0] > 0) return active;
  }

  const start = active.getBoundingClientRect();
  const primaryCenter = direction[0] ? start.x + start.width / 2 : start.y + start.height / 2;
  const crossCenter = direction[0] ? start.y + start.height / 2 : start.x + start.width / 2;
  const sign = direction[0] || direction[1];
  let best;
  let bestScore = Infinity;

  const scope = active.closest("dialog[open], .video-options[open]") || document;
  scope.querySelectorAll(focusable).forEach((element) => {
    if (element === active || element.getAttribute("tabindex") === "-1" || element.classList.contains("skip-link") || !visibleControl(element)) return;
    if (direction[0] && grid?.contains(element)) return;
    const rectangle = element.getBoundingClientRect();
    if (navigationBottom && rectangle.bottom <= navigationBottom) return;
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

  return history.length > 1 && (history.state?.remoteReturnToCard || document.referrer.startsWith(`${location.origin}/`));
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

function restorePageFocus() {
  const previous = document.getElementById(history.state?.remoteFocus || "");
  const anchor = document.getElementById(location.hash.slice(1));
  const initial = document.querySelector("[data-remote-focus]");
  const target = [previous, anchor, initial].find((element) => visibleControl(element) &&
    (element.matches(focusable) || (element === anchor && element.matches('[tabindex="-1"]'))));
  if (target && (document.activeElement === document.body || target === previous || target === anchor)) focusControl(target);
}

window.addEventListener("pageshow", restorePageFocus);

document.addEventListener("click", (event) => {
  if (event.defaultPrevented || event.button !== 0 || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || !(event.target instanceof Element)) return;

  const link = event.target.closest("a[href]");
  if (!link || link.origin !== location.origin || link.hasAttribute("download") || (link.target && link.target !== "_self")) return;

  if (link.matches("[data-remote-return]") && history.state?.remoteReturnToCard && hasPreviousAppPage()) {
    event.preventDefault();
    history.back();
    return;
  }

  if (!link.id) return;

  if (link.id === "nav-search") {
    const search = document.getElementById("catalog-search");
    if (search) {
      event.preventDefault();
      focusControl(search);
      return;
    }
  }

  history.replaceState({ ...history.state, remoteFocus: link.id }, "");
});

document.addEventListener("keydown", (event) => {
  if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey) return;
  const active = document.activeElement;
  const direction = directions[event.key];
  const onVideoTimeline = active?.matches("[data-video-timeline]");
  const leaveVideoTimeline = onVideoTimeline && (direction?.[1] || remoteBackKeys.includes(event.key));
  if (active?.matches(singleLineInput)) {
    if (remoteBackKeys.includes(event.key)) {
      event.preventDefault();
      if (!event.repeat) active.blur();
      return;
    }
    if (!direction?.[1]) return;
  } else if (!leaveVideoTimeline && active?.closest("input, select, textarea, video, audio, [contenteditable]")) {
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
    const search = document.getElementById("nav-search");
    if (search) {
      event.preventDefault();
      search.click();
    }
    return;
  }

  if (!direction) return;
  const target = active === document.body
    ? document.querySelector("[data-remote-focus]") ||
      document.querySelector(".profile-choice, .hero-actions a, .media-card, .auth-form input:not([type=hidden]), .playback-header a") ||
      document.querySelector(".main-nav [aria-current]") || document.getElementById("nav-browse")
    : directionalTarget(active, direction);
  if (!visibleControl(target)) return;

  event.preventDefault();
  if (target !== active) focusControl(target);
});

document.addEventListener("submit", ({ target: form }) => {
  if (!form.matches("[data-long-submit]")) return;

  const button = form.querySelector("button");
  button.textContent = form.dataset.longSubmit;
  button.setAttribute("aria-busy", "true");
});

const pendingFavorites = new Set();
let favoriteUpdates = Promise.resolve();

document.addEventListener("submit", (event) => {
  const form = event.target;
  if (!form.matches("[data-favorite-form]")) return;

  event.preventDefault();
  const url = form.action;
  if (pendingFavorites.has(url)) return;

  const button = form.querySelector("button");
  const body = new FormData(form);
  pendingFavorites.add(url);
  button.setAttribute("aria-busy", "true");
  favoriteUpdates = favoriteUpdates.then(async () => {
    const section = document.querySelector("[data-browse-favorites]");
    const error = document.querySelector("[data-favorite-error]");
    if (section) body.set("tab", section.dataset.browseFavorites);
    if (error) error.hidden = true;

    try {
      const response = await fetch(url, { method: "POST", headers: { Accept: "application/json" }, body });
      if (!response.ok) throw new Error();

      const result = await response.json();
      if (section?.isConnected && result.section) {
        const focusWasInSection = section.contains(document.activeElement);
        section.outerHTML = result.section;
        if (focusWasInSection) document.getElementById("browse-favorites-title").focus({ preventScroll: true });
      }

      document.querySelectorAll("[data-favorite-form]").forEach((control) => {
        if (control.action !== url) return;

        const toggle = control.querySelector("button");
        toggle.setAttribute("aria-pressed", String(result.favorite));
        toggle.title = result.favorite ? control.dataset.removeLabel : control.dataset.addLabel;
        control.elements.namedItem("favorite").value = String(!result.favorite);
      });
    } catch {
      if (error) error.hidden = false;
    } finally {
      pendingFavorites.delete(url);
      button.removeAttribute("aria-busy");
    }
  });
}, true);

function showMediaMetadata({ title, artist, album, cover }) {
  if (!navigator.mediaSession || !("MediaMetadata" in window)) return;
  navigator.mediaSession.metadata = new MediaMetadata({
    title, artist, album,
    artwork: cover && !cover.hidden && cover.naturalWidth > 0 ? [{ src: cover.src }] : []
  });
}

function playbackTime(seconds) {
  const total = Math.floor(seconds);
  const hours = Math.floor(total / 3600);
  const minutes = Math.floor((total % 3600) / 60);
  const remainder = String(total % 60).padStart(2, "0");
  if (hours) return hours + ":" + String(minutes).padStart(2, "0") + ":" + remainder;
  return minutes + ":" + remainder;
}

function trackPlaybackProgress(player, { feedback, loading, signal, onListen } = {}) {
  const playback = createMediaPlayback(player, { feedback, loading, signal });
  let lastWrite = 0;
  let lastPosition;
  let lastCompleted;
  let playbackId;
  let queued = Promise.resolve();

  function resetProgress() {
    lastWrite = 0;
    lastPosition = undefined;
    lastCompleted = undefined;
    if (onListen) {
      const randomWords = crypto.getRandomValues(new Uint32Array(4));
      playbackId = Array.from(randomWords, (word) => word.toString(16).padStart(8, "0")).join("");
    }
  }

  resetProgress();
  function saveProgress(force = false, immediate = false) {
    const url = player.dataset.progressUrl;
    if (!url || player.currentSrc !== player.src || player.readyState === 0) return;
    if (!Number.isFinite(player.currentTime) || !Number.isFinite(player.duration)) return;
    if (!force && Date.now() - lastWrite < 10000) return;
    if (lastPosition === player.currentTime && lastCompleted === player.ended) return queued;

    lastWrite = Date.now();
    lastPosition = player.currentTime;
    lastCompleted = player.ended;
    const options = {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken() },
      body: JSON.stringify({
        position: player.currentTime, duration: player.duration, completed: player.ended, playback_id: playbackId
      }),
      keepalive: true
    };
    const persist = () => fetch(url, options).then(async (response) => {
      if (onListen && response.ok && response.status !== 204) onListen(url, await response.json());
    }).catch(() => {});
    if (immediate) {
      return persist();
    } else {
      queued = queued.then(persist);
      return queued;
    }
  }

  player.addEventListener("timeupdate", () => { if (!player.paused && player.currentTime > 0) saveProgress(); }, { signal });
  player.addEventListener("pause", () => saveProgress(true), { signal });
  player.addEventListener("ended", () => saveProgress(true), { signal });
  window.addEventListener("pagehide", () => { if (player.currentTime > 0) saveProgress(true, true); }, { signal });
  return {
    playback,
    save: () => saveProgress(true),
    restart() {
      saveProgress(true);
      resetProgress();
    },
    changeSource(track) {
      saveProgress(true);
      resetProgress();
      player.dataset.progressUrl = track.progressUrl;
      playback.load(track.playbackUrl, { position: Number(track.resume) || 0, originalUrl: track.streamUrl });
    }
  };
}

let page;
let music;
let pageCleanup;
let restoringVisit = false;
let cardVisitUrl;

function initializePage(autoplay = true) {
  const nextPage = document.querySelector("[data-site-page]");
  if (!nextPage || nextPage === page) return;

  pageCleanup?.();
  page = nextPage;
  const lifecycle = new AbortController();
  const { signal } = lifecycle;
  const shelfUpdates = new Map();
  const shelfObserver = "ResizeObserver" in window
    ? new ResizeObserver((entries) => entries.forEach(({ target }) => shelfUpdates.get(target)?.()))
    : null;
  page.querySelectorAll("[data-shelf]").forEach((shelf) => {
    shelfUpdates.set(shelf.querySelector("[data-shelf-row]"), initializeShelf(shelf, shelfObserver));
  });
  page.querySelectorAll("[data-hide-on-error]").forEach((image) => {
    const hide = () => { image.hidden = true; };
    image.addEventListener("error", hide, { once: true, signal });
    if (image.complete && image.naturalWidth === 0) hide();
  });
  const install = page.querySelector("[data-install]");
  if (install) install.hidden = !installation;

  const session = document.querySelector("[data-music-session]");
  if (session && !music) music = initializeAlbumPlayer(session);
  const video = page.querySelector("[data-video-view]");
  music?.showPage(page.querySelector("[data-album-player]"), { video: Boolean(video), autoplay });

  let leaveVideo;
  if (video) {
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
    leaveVideo = () => {
      progress.save();
      player.pause();
      disposeVideo();
    };
  }
  pageCleanup = () => {
    leaveVideo?.();
    lifecycle.abort();
    shelfObserver?.disconnect();
  };
}

document.addEventListener("turbo:before-render", (event) => {
  const incoming = event.detail.newBody.querySelector("[data-site-page]");
  const profile = document.body.dataset.profileId;
  if (!profile || !incoming) return;
  if (event.detail.newBody.dataset.profileId !== profile) {
    event.detail.render = () => window.location.reload();
    return;
  }

  event.detail.render = () => {
    // Keeping the audio connected also keeps its buffer and playback position.
    pageCleanup?.();
    pageCleanup = undefined;
    document.querySelector("[data-site-page]").replaceWith(incoming);
    document.documentElement.style.cssText = incoming.dataset.accentStyle;
  };
});

document.addEventListener("turbo:visit", ({ detail: { action, url } }) => {
  restoringVisit = action === "restore";
  cardVisitUrl = undefined;
  if (action !== "advance" || url === location.href) return;

  const sourceLink = document.getElementById(history.state?.remoteFocus || "");
  if (sourceLink?.matches(".media-card") && sourceLink.href === url) cardVisitUrl = url;
});

document.addEventListener("turbo:render", () => {
  initializePage(!restoringVisit);
});

document.addEventListener("turbo:load", ({ detail: { url } }) => {
  initializePage(!restoringVisit);
  restoringVisit = false;
  if (cardVisitUrl === url) history.replaceState({ ...history.state, remoteReturnToCard: true }, "");
  cardVisitUrl = undefined;
  restorePageFocus();
});

document.addEventListener("DOMContentLoaded", () => initializePage());
