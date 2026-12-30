function initializeVideoPlayer(view, player, progress, signal) {
  const toggle = view.querySelector("[data-video-toggle]");
  const playIcon = toggle.querySelector("[data-video-play]");
  const pauseIcon = toggle.querySelector("[data-video-pause]");
  const skipButtons = view.querySelectorAll("[data-video-seek]");
  const timeline = view.querySelector("[data-video-timeline]");
  const elapsed = view.querySelector("[data-video-elapsed]");
  const durationText = view.querySelector("[data-video-duration]");
  const fullscreen = view.querySelector("[data-video-fullscreen]");
  const expandIcon = fullscreen.querySelector("[data-video-expand]");
  const collapseIcon = fullscreen.querySelector("[data-video-collapse]");
  const menus = Array.from(view.querySelectorAll(".video-options"));
  const subtitleButtons = view.querySelectorAll("[data-video-subtitle]");
  const audioButtons = view.querySelectorAll("[data-video-audio]");
  const speedButtons = view.querySelectorAll("[data-video-speed]");
  const subtitleTracks = new Map(Array.from(player.querySelectorAll("track[data-subtitle-key]"), (element) => [
    element.dataset.subtitleKey, element.track
  ]));
  const supportsFullscreen = document.fullscreenEnabled && typeof view.requestFullscreen === "function";
  const supportsNativeFullscreen = typeof player.webkitEnterFullscreen === "function";
  const touchPlayer = window.matchMedia("(pointer: coarse)");
  const hoveredControls = '[data-video-overlay] :is(a, button, input, summary, .video-menu):hover';
  let hideTimer;
  let draggingTimeline = false;
  let saveAfterSeek = false;
  let scrubbingPointer;
  let revealOnTap = false;
  let subtitleWrite = Promise.resolve();

  function setLabel(button, label) {
    button.setAttribute("aria-label", label);
    button.title = label;
  }

  function showControls() {
    window.clearTimeout(hideTimer);
    view.classList.remove("is-idle");
    if (player.paused || player.ended || player.error || draggingTimeline || menus.some((menu) => menu.open)) return;
    if (!touchPlayer.matches && view.querySelector(hoveredControls)) return;

    hideTimer = window.setTimeout(() => view.classList.add("is-idle"), 3000);
  }

  function syncPlayback() {
    const playing = !player.paused && !player.ended && !player.error;
    playIcon.hidden = playing;
    pauseIcon.hidden = !playing;
    setLabel(toggle, playing ? toggle.dataset.pauseLabel : toggle.dataset.playLabel);
    showControls();
  }

  function play() {
    if (player.ended) progress.restart();
    progress.playback.play();
  }

  function togglePlayback() {
    if (player.paused || player.ended) play();
    else progress.playback.pause();
  }

  function seekTo(position) {
    if (progress.playback.seek(position)) saveAfterSeek = true;
    syncTimeline();
  }

  function seekBy(seconds) {
    seekTo(progress.playback.timeline().position + seconds);
  }

  function syncTimeline() {
    const state = progress.playback.timeline();
    const duration = state.duration;
    const seekable = duration > 0;
    timeline.disabled = !seekable;
    skipButtons.forEach((button) => { button.disabled = !seekable; });

    // Native range input owns its thumb throughout a pointer gesture. The
    // real player may keep playing, buffer or replace its MediaSource.
    const position = Math.max(0, Math.min(draggingTimeline ? timeline.valueAsNumber : state.position, duration));
    let bufferedEnd = position;
    for (let index = 0; index < player.buffered.length; index += 1) {
      if (player.buffered.start(index) <= position && player.buffered.end(index) >= position) {
        bufferedEnd = player.buffered.end(index);
        break;
      }
    }

    if (!draggingTimeline) {
      timeline.max = Math.ceil(duration);
      timeline.value = Math.floor(position);
    }
    timeline.style.setProperty("--range-fill", (duration ? 100 * position / duration : 0) + "%");
    timeline.style.setProperty("--range-buffer", (duration ? Math.min(100, 100 * bufferedEnd / duration) : 0) + "%");
    elapsed.textContent = playbackTime(position);
    durationText.textContent = seekable ? playbackTime(duration) : "–:––";
    timeline.setAttribute("aria-valuetext", elapsed.textContent);
  }

  function syncFullscreen() {
    const expanded = document.fullscreenElement === view || Boolean(player.webkitDisplayingFullscreen);
    expandIcon.hidden = expanded;
    collapseIcon.hidden = !expanded;
    setLabel(fullscreen, expanded ? fullscreen.dataset.exitLabel : fullscreen.dataset.enterLabel);
    showControls();
  }

  async function toggleFullscreen() {
    try {
      if (document.fullscreenElement === view) await document.exitFullscreen();
      else if (player.webkitDisplayingFullscreen) player.webkitExitFullscreen();
      else if (supportsFullscreen) await view.requestFullscreen();
      else if (supportsNativeFullscreen) player.webkitEnterFullscreen();
    } catch {
      syncFullscreen();
    }
  }

  function closeMenu(menu, restoreFocus = false) {
    menu.open = false;
    if (restoreFocus) menu.querySelector("summary").focus({ preventScroll: true });
  }

  function syncSubtitles() {
    const activeTrack = Array.from(subtitleTracks).find(([, track]) => track.mode === "showing");
    const selection = activeTrack?.[0] || "off";
    subtitleButtons.forEach((button) => {
      button.setAttribute("aria-pressed", String(button.dataset.videoSubtitle === selection));
    });
    return selection;
  }

  function selectSubtitle(selection) {
    const selected = subtitleTracks.get(selection);
    for (const track of Array.from(player.textTracks)) {
      if (track.kind === "subtitles" || track.kind === "captions") {
        const mode = track === selected ? "showing" : "disabled";
        if (track.mode !== mode) track.mode = mode;
      }
    }
    syncSubtitles();
  }

  function saveSubtitlePreference(selection) {
    const options = {
      method: "PATCH",
      headers: { "Content-Type": "application/json", "X-CSRF-Token": csrfToken() },
      body: JSON.stringify({ track: selection }),
      keepalive: true
    };
    subtitleWrite = subtitleWrite.then(() => fetch(view.dataset.subtitlePreferenceUrl, options)).catch(() => {});
  }

  function syncSpeed() {
    speedButtons.forEach((button) => {
      button.setAttribute("aria-pressed", String(Number(button.dataset.videoSpeed) === player.playbackRate));
    });
  }

  const listen = (target, type, handler, options = {}) => target.addEventListener(type, handler, { ...options, signal });
  listen(toggle, "click", togglePlayback);
  listen(player, "pointerdown", (event) => {
    revealOnTap = event.pointerType === "touch" && view.classList.contains("is-idle");
  });
  listen(player, "click", () => {
    const openMenu = menus.find((menu) => menu.open);
    if (openMenu) closeMenu(openMenu);
    else if (revealOnTap || (touchPlayer.matches && view.classList.contains("is-idle"))) showControls();
    else togglePlayback();
    revealOnTap = false;
  });
  skipButtons.forEach((button) => {
    listen(button, "click", () => seekBy(Number(button.dataset.videoSeek)));
  });
  listen(timeline, "input", () => {
    if (draggingTimeline) syncTimeline();
    else seekTo(timeline.valueAsNumber);
  });
  listen(player, "playback-seek-finished", (event) => {
    if (event.detail.completed && saveAfterSeek && player.paused) progress.save();
    saveAfterSeek = false;
    syncTimeline();
  });
  listen(fullscreen, "click", toggleFullscreen);
  listen(document, "fullscreenchange", syncFullscreen);
  listen(player, "webkitbeginfullscreen", syncFullscreen);
  listen(player, "webkitendfullscreen", syncFullscreen);

  menus.forEach((menu) => {
    listen(menu, "toggle", () => {
      if (menu.open) {
        menus.filter((other) => other !== menu && other.open).forEach((other) => closeMenu(other));
        const selected = menu.querySelector('[aria-pressed="true"], [aria-current="true"]');
        if (selected) focusControl(selected);
      }
      showControls();
    });
    listen(menu, "focusout", (event) => {
      if (menu.open && event.relatedTarget && !menu.contains(event.relatedTarget)) closeMenu(menu);
    });
  });
  subtitleButtons.forEach((button) => {
    listen(button, "click", () => {
      const selection = button.dataset.videoSubtitle;
      selectSubtitle(selection);
      saveSubtitlePreference(selection);
      closeMenu(button.closest("details"), true);
    });
  });
  audioButtons.forEach((button) => {
    listen(button, "click", () => {
      if (button.getAttribute("aria-pressed") !== "true") {
        progress.save();
        progress.playback.load(button.dataset.videoAudio, { position: player.currentTime, autoplay: !player.paused });
        audioButtons.forEach((option) => option.setAttribute("aria-pressed", String(option === button)));
      }
      closeMenu(button.closest("details"), true);
    });
  });
  speedButtons.forEach((button) => {
    listen(button, "click", () => {
      player.playbackRate = Number(button.dataset.videoSpeed);
      closeMenu(button.closest("details"), true);
    });
  });

  ["play", "playing", "pause", "ended", "emptied", "error"].forEach((event) => listen(player, event, syncPlayback));
  ["timeupdate", "progress", "loadedmetadata", "durationchange", "emptied", "error"].forEach((event) => {
    listen(player, event, syncTimeline);
  });
  listen(player, "ratechange", syncSpeed);
  listen(player.textTracks, "change", () => {
    const selection = syncSubtitles();
    if (player.webkitDisplayingFullscreen && subtitleTracks.size) saveSubtitlePreference(selection);
  });
  listen(view, "click", (event) => {
    menus.filter((menu) => menu.open && !menu.contains(event.target)).forEach((menu) => closeMenu(menu));
  });
  listen(view, "focusin", showControls);
  listen(view, "pointermove", (event) => {
    if (event.pointerType !== "touch") showControls();
  });
  listen(view, "pointerleave", showControls);
  listen(timeline, "pointerdown", (event) => {
    if (!event.isPrimary || event.button !== 0 || timeline.disabled) return;
    draggingTimeline = true;
    scrubbingPointer = event.pointerId;
    showControls();
  });
  listen(document, "pointerup", (event) => {
    if (!draggingTimeline || event.pointerId !== scrubbingPointer) return;
    const target = timeline.valueAsNumber;
    draggingTimeline = false;
    scrubbingPointer = undefined;
    seekTo(target);
    showControls();
  });
  listen(document, "pointercancel", (event) => {
    if (!draggingTimeline || event.pointerId !== scrubbingPointer) return;
    draggingTimeline = false;
    scrubbingPointer = undefined;
    syncTimeline();
    showControls();
  });

  const mediaActions = {
    MediaPlayPause: togglePlayback,
    MediaPlay: play,
    MediaPause: progress.playback.pause,
    MediaRewind: () => seekBy(-10),
    MediaFastForward: () => seekBy(10)
  };
  const shortcuts = {
    k: togglePlayback,
    j: mediaActions.MediaRewind,
    l: mediaActions.MediaFastForward,
    f: toggleFullscreen
  };
  listen(document, "keydown", (event) => {
    if (event.defaultPrevented || event.isComposing || event.altKey || event.ctrlKey || event.metaKey) return;

    showControls();
    const openMenu = menus.find((menu) => menu.open);
    if (openMenu && remoteBackKeys.includes(event.key)) {
      event.preventDefault();
      closeMenu(openMenu, true);
      return;
    }

    const key = event.key.toLowerCase();
    let action = Object.hasOwn(mediaActions, event.key) ? mediaActions[event.key] : null;
    if (!action && !event.target.closest?.("input, select, textarea, [contenteditable]")) {
      if (Object.hasOwn(shortcuts, key)) action = shortcuts[key];
      if (key === " " && (event.target === document.body || event.target === player)) action = togglePlayback;
    }
    if (!action || event.shiftKey) return;

    event.preventDefault();
    if (!event.repeat || ["j", "l", "mediarewind", "mediafastforward"].includes(key)) action();
  }, { capture: true, signal });

  syncPlayback();
  syncTimeline();
  syncFullscreen();
  const savedSubtitle = view.dataset.savedSubtitle;
  if (savedSubtitle === "off" || subtitleTracks.has(savedSubtitle)) selectSubtitle(savedSubtitle);
  else syncSubtitles();
  syncSpeed();
  fullscreen.hidden = !supportsFullscreen && !supportsNativeFullscreen;
  view.querySelectorAll("[data-video-enhanced]").forEach((control) => { control.hidden = false; });
  view.classList.add("is-ready");
  return () => window.clearTimeout(hideTimer);
}
