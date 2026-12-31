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

const directions = { ArrowLeft: [-1, 0], ArrowUp: [0, -1], ArrowRight: [1, 0], ArrowDown: [0, 1] };
const focusable = 'a[href], button:not(:disabled), input:not(:disabled), select:not(:disabled), textarea:not(:disabled), summary, [tabindex="0"]';
const remoteBackKeys = ["BrowserBack", "GoBack", "Back", "Escape"];
const singleLineInput = 'input:not([type]), input[type="text"], input[type="search"], input[type="email"], input[type="url"], input[type="tel"], input[type="password"]';

function visibleControl(element) {
  if (!element || element.closest("[hidden], [inert]") || !element.getClientRects().length) return false;

  const disclosure = element.closest("details:not([open])");
  return (!disclosure || disclosure.firstElementChild === element.closest("summary")) && getComputedStyle(element).visibility === "visible";
}

function revealNavigationLink(element, nav) {
  const area = nav.getBoundingClientRect();
  const link = element.getBoundingClientRect();
  if (link.left < area.left) nav.scrollLeft += link.left - area.left;
  else if (link.right > area.right) nav.scrollLeft += link.right - area.right;
}

function focusControl(element) {
  element.focus({ preventScroll: true });
  const nav = element.closest(".main-nav");
  if (nav) {
    revealNavigationLink(element, nav);
  } else {
    element.scrollIntoView({ block: "nearest", inline: "nearest" });
  }
}

function directionalTarget(active, direction) {
  const navigation = active.closest(".topbar");
  if (navigation) {
    if (direction[0]) {
      const links = Array.from(navigation.querySelectorAll("a[href], button:not(:disabled)")).filter(visibleControl);
      const index = links.indexOf(active);
      return index < 0 ? active : links[index + direction[0]] || active;
    }
    if (direction[1] < 0) return active;
  }
  const navigationBottom = navigation?.getBoundingClientRect().bottom;
  const episodeRow = active.closest(".episode-row");
  const episodePlay = episodeRow?.querySelector(".episode-play");
  if (episodePlay && direction[0]) {
    const controls = [episodeRow.querySelector(".episode-card"), episodePlay, episodeRow.querySelector(".favorite-button")].filter(visibleControl);
    const index = controls.indexOf(active);
    if (index >= 0) return controls[index + direction[0]] || active;
  }
  const card = active.closest(".media-card-shell")?.querySelector(".media-card");
  if (card && active.matches(".favorite-button, [data-continue-dismiss]") && direction[0] < 0) return card;

  const grid = active.closest("[data-remote-grid]");
  if (grid && direction[0]) {
    // Card actions remain reachable by the remote before advancing to the next card.
    if (card === active && direction[0] > 0) {
      const action = card.closest(".media-card-shell").querySelector(".favorite-button, [data-continue-dismiss]");
      if (visibleControl(action)) return action;
    }
    const cards = Array.from(grid.querySelectorAll(".media-card"));
    const adjacent = cards[cards.indexOf(card || active) + direction[0]];
    if (adjacent && adjacent.getBoundingClientRect().top === (card || active).getBoundingClientRect().top) return adjacent;
    return active;
  }

  if (grid && card && direction[1]) {
    const start = card.getBoundingClientRect();
    const candidates = Array.from(grid.querySelectorAll(".media-card")).filter(visibleControl)
      .map(element => ({ element, rect: element.getBoundingClientRect() }))
      .filter(({ rect }) => (rect.top - start.top) * direction[1] > 1);
    if (candidates.length) {
      const rowTop = direction[1] > 0 ? Math.min(...candidates.map(({ rect }) => rect.top)) : Math.max(...candidates.map(({ rect }) => rect.top));
      const center = start.left + start.width / 2;
      return candidates.filter(({ rect }) => Math.abs(rect.top - rowTop) < 1)
        .sort((a, b) => Math.abs(a.rect.left + a.rect.width / 2 - center) - Math.abs(b.rect.left + b.rect.width / 2 - center))[0].element;
    }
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
    if (grid?.contains(element)) return;
    const rectangle = element.getBoundingClientRect();
    if (navigationBottom && rectangle.bottom <= navigationBottom) return;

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

  // An explicit saga or playback destination is not browser history: the
  // previous history entry can be another player or a different season.
  const exactReturn = Array.from(document.querySelectorAll("a[data-remote-return-exact][href]")).find(visibleControl) ||
    document.querySelector("a[data-remote-return-exact][data-remote-back-fallback][hidden][href]");
  if (exactReturn) {
    event.preventDefault();
    if (!event.repeat) exactReturn.click();
    return;
  }

  if (hasPreviousAppPage()) {
    event.preventDefault();
    if (!event.repeat) history.back();
    return;
  }

  const fallback = Array.from(document.querySelectorAll("a[data-remote-return][href]")).find(visibleControl) ||
    document.querySelector("a[data-remote-back-fallback][href]");
  if (fallback) {
    event.preventDefault();
    if (!event.repeat) fallback.click();
  }
}

let catalogFilterFocusId;
document.addEventListener("change", (event) => {
  const select = event.target;
  if (!select.matches?.("select[data-catalog-filter]") || !select.form) return;
  catalogFilterFocusId = select.id;
  select.form.requestSubmit();
});

function restorePageFocus() {
  const nav = document.querySelector(".flat-catalog-navigation .main-nav");
  const current = nav?.querySelector('[aria-current="page"], [aria-current="location"]');
  if (current) revealNavigationLink(current, nav);
  const previous = document.getElementById(history.state?.remoteFocus || "");
  const anchor = document.getElementById(location.hash.slice(1));
  const initial = document.querySelector("[data-remote-focus]") || document.querySelector(".cinema-page:not(.catalog-detail-page) [data-remote-grid] .media-card");
  const filterControl = catalogFilterFocusId && document.getElementById(catalogFilterFocusId);
  catalogFilterFocusId = undefined;
  const target = [previous, anchor, filterControl, initial].find((element) => visibleControl(element) &&
    (element.matches(focusable) || (element === anchor && element.matches('[tabindex="-1"]'))));
  if (target && (document.activeElement === document.body || target === previous || target === anchor || target === filterControl)) focusControl(target);
}

window.addEventListener("pageshow", restorePageFocus);

document.addEventListener("click", (event) => {
  if (event.defaultPrevented || event.button !== 0 || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey || !(event.target instanceof Element)) return;

  const link = event.target.closest("a[href]");
  if (!link || link.origin !== location.origin || link.hasAttribute("download") || (link.target && link.target !== "_self")) return;

  if (link.matches("[data-remote-return]:not([data-remote-return-exact])") && history.state?.remoteReturnToCard && hasPreviousAppPage()) {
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
  if (active?.matches("select[data-catalog-filter]") || active?.matches("select[data-remote-picker]")) {
    // Native pickers keep their own arrows, selection and Escape while open.
    const pickerOpen = window.CSS?.supports("selector(select:open)") && active.matches("select:open");
    if (!remoteBackKeys.includes(event.key) || pickerOpen) return;
    event.preventDefault();
    if (event.repeat) return;
    if (active.matches("select[data-remote-picker]")) {
      const submit = active.form?.querySelector("button[type=submit]:not(:disabled)");
      if (visibleControl(submit)) focusControl(submit);
      else active.blur();
      return;
    }
    const resultsId = active.getAttribute?.("aria-controls");
    const controlledResults = resultsId && document.getElementById(resultsId);
    const controlledTarget = controlledResults && Array.from(controlledResults.querySelectorAll("a[href]")).find(visibleControl);
    const result = controlledTarget || Array.from(document.querySelectorAll("main [data-remote-grid] .media-card, main [data-remote-grid] a[href]")).find(visibleControl);
    const navigation = document.querySelector(".topbar [aria-current]") || document.getElementById("nav-search");
    const target = result || navigation;
    if (visibleControl(target)) focusControl(target);
    else active.blur();
    return;
  }
  if (active?.matches("[data-discussion-rating-option]")) {
    // Radio navigation and toggle are explicit so neither OK nor arrows
    // accidentally submit the composer. Vertical arrows leave the group.
    if (["Enter", "Select", "OK", " "].includes(event.key)) {
      event.preventDefault();
      if (!event.repeat) toggleDiscussionRating(active);
      return;
    }
    if (direction?.[0]) {
      event.preventDefault();
      const group = active.closest("[data-discussion-stars]");
      const options = Array.from(group.querySelectorAll("input[type=radio]"));
      const next = options[(options.indexOf(active) + direction[0] + options.length) % options.length];
      updateDiscussionRating(group, next.value);
      next.focus({ preventScroll: true });
      return;
    }
    if (!direction?.[1]) return;
  } else if (active?.matches(singleLineInput)) {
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
      document.querySelector(".topbar [aria-current]") || document.getElementById("nav-search")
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

const favoriteFocus = new WeakSet();
let continueFocusIndex;

document.addEventListener("submit", (event) => {
  if (event.target.matches("[data-favorite-form]") && event.submitter === document.activeElement) favoriteFocus.add(event.target);
  if (event.submitter?.matches("[data-continue-dismiss]")) {
    const cards = Array.from(document.querySelectorAll("#continue-watching .media-card-shell"));
    continueFocusIndex = event.submitter === document.activeElement ? cards.findIndex((card) => card.contains(event.submitter)) : undefined;
  }
}, true);
document.addEventListener("turbo:before-render", () => { continueFocusIndex = undefined; });

document.addEventListener("turbo:submit-start", (event) => {
  if (!event.target.matches("[data-favorite-form]")) return;

  const error = document.querySelector("[data-favorite-error]");
  if (error) error.hidden = true;
});

document.addEventListener("turbo:submit-end", (event) => {
  const form = event.target;
  if (form.matches(".continue-dismiss-form") && !event.detail.success) continueFocusIndex = undefined;
  if (!form.matches("[data-favorite-form]")) return;

  if (favoriteFocus.delete(form)) {
    requestAnimationFrame(() => {
      if (form.isConnected && document.activeElement === document.body) form.querySelector("button")?.focus({ preventScroll: true });
    });
  }
  if (!event.detail.success && form.isConnected) {
    const error = document.querySelector("[data-favorite-error]");
    if (error) error.hidden = false;
  }
});

document.addEventListener("turbo:before-stream-render", (event) => {
  const target = event.target.getAttribute("target");
  if (target === "continue-watching") {
    const section = document.getElementById(target);
    const focused = document.activeElement;
    const focusedIndex = Array.from(section?.querySelectorAll(".media-card-shell") || []).findIndex((card) => card.contains(focused));
    const index = continueFocusIndex ?? focusedIndex;
    continueFocusIndex = undefined;
    const render = event.detail.render;
    event.detail.render = async (stream) => {
      await render(stream);
      if (index >= 0 && (!focused.isConnected || document.activeElement === document.body)) {
        const cards = document.getElementById(target)?.querySelectorAll(".media-card") || [];
        const next = cards[Math.min(index, cards.length - 1)] || document.querySelector("main [data-remote-grid] .media-card") ||
          document.querySelector(".topbar [aria-current=page]");
        next?.focus({ preventScroll: true });
      }
    };
    return;
  }
  if (!target?.startsWith("browse-favorites-")) return;

  const section = document.getElementById(target);
  const focused = document.activeElement;
  const focusedInside = section?.contains(focused);

  const render = event.detail.render;
  event.detail.render = async (stream) => {
    await render(stream);
    if (focusedInside && (!focused.isConnected || focused.closest("[hidden]"))) {
      const next = document.querySelector("[data-browse-favorites]:not([hidden]) #browse-favorites-title") ||
        document.querySelector("main [data-remote-grid] .media-card") ||
        document.querySelector(".topbar [aria-current=page]");
      next?.focus({ preventScroll: true });
    }
  };
});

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

const nextProgressStamp = progressStamps();

function trackPlaybackProgress(player, { feedback, loading, seekFrame, signal, onListen, onStateChange } = {}) {
  const playback = createMediaPlayback(player, { feedback, loading, seekFrame, signal, onStateChange });
  const delivery = new ProgressDelivery({
    nextStamp: nextProgressStamp,
    send: async ({ url, csrf, ...body }) => {
      const response = await fetch(url, {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-CSRF-Token": csrf },
        body: JSON.stringify(body),
        keepalive: true
      });
      if (!response.ok) return false;

      if (onListen && response.status !== 204) onListen(url, await response.json());
      return true;
    }
  });
  let playbackId;
  let consumption;
  const playbackProfileId = document.body.dataset.profileId;

  function resetProgress(measurement) {
    delivery.reset();
    const continuing = onListen && measurement && typeof measurement.playbackId === "string" && /^[0-9a-f]{32}$/.test(measurement.playbackId) &&
      PlaybackConsumption.restore(measurement.consumption);
    consumption = continuing || new PlaybackConsumption(randomPlaybackId());
    playbackId = onListen ? (continuing ? measurement.playbackId : randomPlaybackId()) : undefined;
    return Boolean(continuing);
  }

  resetProgress();
  function saveProgress(force = false, immediate = false) {
    const url = player.dataset.progressUrl;
    if (!url || playback.seeking() || player.seeking || player.currentSrc !== player.src || player.readyState === 0) return;
    if (!Number.isFinite(player.currentTime) || !Number.isFinite(player.duration)) return;

    return delivery.save({
      url, csrf: csrfToken(),
      position: player.currentTime, duration: player.duration, completed: player.ended, playback_id: playbackId,
      progress_revision: player.dataset.progressRevision === undefined ? undefined : Number(player.dataset.progressRevision),
      playback_profile_id: playbackProfileId, playback_consumption: consumption.payload(), playback_coverage: consumption.coverage()
    }, { force, immediate });
  }

  player.addEventListener("playing", () => {
    if (player.readyState >= 2 && !playback.seeking() && !player.seeking && player.currentSrc === player.src) {
      consumption.observe({ position: player.currentTime, clock: performance.now(), date: Date.now(), rate: player.playbackRate });
    }
  }, { signal });
  player.addEventListener("timeupdate", () => {
    if (player.paused || playback.seeking() || player.seeking || player.readyState < 2 || player.currentSrc !== player.src) {
      consumption.discontinue();
      return;
    }
    consumption.observe({ position: player.currentTime, clock: performance.now(), date: Date.now(), rate: player.playbackRate });
    if (player.currentTime > 0) saveProgress();
  }, { signal });
  ["seeking", "waiting", "pause", "ended", "ratechange", "emptied"].forEach((event) => {
    player.addEventListener(event, () => consumption.discontinue(), { signal });
  });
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
    measurementFor(track) {
      if (!onListen || !playbackId || player.ended || player.dataset.progressUrl !== track.progressUrl) return;
      const trackId = track.progressUrl?.match(/^\/titulo\/([1-9][0-9]{0,15})\/actividad$/)?.[1];
      if (trackId) return { trackId, playbackId, consumption: consumption.checkpoint() };
    },
    changeSource(track, { autoplay = true, recovering = false, measurement } = {}) {
      saveProgress(true);
      const trackId = track.progressUrl?.match(/^\/titulo\/([1-9][0-9]{0,15})\/actividad$/)?.[1];
      const continuing = resetProgress(recovering && trackId && measurement?.trackId === trackId ? measurement : undefined);
      if (recovering && !continuing) autoplay = false;
      player.dataset.progressUrl = track.progressUrl;
      playback.load(track.playbackUrl, { position: Number(track.resume) || 0, originalUrl: track.streamUrl, directType: track.streamType, autoplay });
    }
  };
}

let activePage;
let music;
let restoringVisit = false;
let cardVisitUrl;
let initialDocument = true;
const navigationType = window.performance?.getEntriesByType?.("navigation")?.[0]?.type ||
  ({ 0: "navigate", 1: "reload", 2: "back_forward" })[window.performance?.navigation?.type];
const hardReload = navigationType === "reload";
// When Turbo detects a tracked asset change it assigns location.href. Some
// browsers report this as a navigation, not a reload. The one-shot handoff
// still requires an explicit refresh marker and exact same-page referrer.
function sameDestinationNavigation() {
  if (navigationType !== "navigate" || !document.referrer) return false;
  try {
    const previous = new URL(document.referrer);
    return previous.origin === location.origin && previous.pathname === location.pathname && previous.search === location.search;
  } catch { return false; }
}
let refreshingInterface;

document.addEventListener("click", (event) => {
  const link = event.target.closest?.("[data-refresh-interface]");
  if (!link || event.button !== 0 || event.metaKey || event.ctrlKey || event.shiftKey || event.altKey || !window.Turbo) return;
  event.preventDefault();
  event.stopImmediatePropagation();
  window.Turbo.cache.clear();
  const url = new URL(location.href);
  url.hash = "";
  refreshingInterface = url.href;
  window.Turbo.visit(url.href, { action: "replace" });
}, true);

document.addEventListener("turbo:before-fetch-response", (event) => {
  if (refreshingInterface && event.detail.fetchResponse.location.href !== refreshingInterface) refreshingInterface = undefined;
});
document.addEventListener("turbo:reload", (event) => {
  if (refreshingInterface && event.detail.reason === "tracked_element_mismatch") {
    refreshingInterface = undefined;
    music?.willReloadInterface();
  }
});

function initializePage(autoplay = true) {
  const page = document.querySelector("[data-site-page]");
  if (!page || page === activePage?.element) return;

  activePage?.disconnect();
  const session = document.querySelector("[data-music-session]");
  const reload = initialDocument && hardReload;
  const sameDestination = initialDocument && sameDestinationNavigation();
  if (session && !music) music = initializeAlbumPlayer(session, { reload, sameDestinationNavigation: sameDestination });

  const interfaceReload = initialDocument && music?.arrivedFromInterfaceRefresh;
  document.documentElement.style.cssText = page.dataset.accentStyle;
  activePage = new SitePage(page, { music, autoplay: autoplay && !reload && !interfaceReload && !refreshingInterface, installation });
  initialDocument = false;
}

document.addEventListener("turbo:before-render", (event) => {
  const profile = document.body.dataset.profileId;
  if (profile && event.detail.newBody.dataset.profileId !== profile) {
    event.detail.render = () => window.location.reload();
    return;
  }

  activePage?.disconnect();
  activePage = undefined;
});

document.addEventListener("turbo:visit", ({ detail: { action, url } }) => {
  if (refreshingInterface && (action !== "replace" || url !== refreshingInterface)) refreshingInterface = undefined;
  restoringVisit = action === "restore";
  if (restoringVisit) catalogFilterFocusId = undefined;
  cardVisitUrl = undefined;
  if (action !== "advance" || url === location.href) return;

  const sourceLink = document.getElementById(history.state?.remoteFocus || "");
  if (sourceLink?.matches(".media-card, .episode-card, .saga-series-link, .saga-play, .episode-play") && sourceLink.href === url) cardVisitUrl = url;
});

document.addEventListener("turbo:render", () => {
  initializePage(!restoringVisit);
});

document.addEventListener("turbo:load", ({ detail: { url } }) => {
  initializePage(!restoringVisit);
  restoringVisit = false;
  refreshingInterface = undefined;
  if (cardVisitUrl === url) history.replaceState({ ...history.state, remoteReturnToCard: true }, "");
  cardVisitUrl = undefined;
  restorePageFocus();
});

document.addEventListener("DOMContentLoaded", () => initializePage());
