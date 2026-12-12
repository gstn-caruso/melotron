function initializeVideoPlayer(view, player, savePausedProgress, signal) {
  const toggle = view.querySelector("[data-video-toggle]");
  const playIcon = toggle.querySelector("[data-video-play]");
  const pauseIcon = toggle.querySelector("[data-video-pause]");
  const skipButtons = view.querySelectorAll("[data-video-seek]");
  const timeline = view.querySelector("[data-video-timeline]");
  const elapsed = view.querySelector("[data-video-elapsed]");
  const durationText = view.querySelector("[data-video-duration]");
  const mute = view.querySelector("[data-video-mute]");
  const soundIcon = mute.querySelector("[data-video-sound]");
  const silentIcon = mute.querySelector("[data-video-silent]");
  const volume = view.querySelector("[data-video-volume]");
  const fullscreen = view.querySelector("[data-video-fullscreen]");
  const expandIcon = fullscreen.querySelector("[data-video-expand]");
  const collapseIcon = fullscreen.querySelector("[data-video-collapse]");
  const menus = Array.from(view.querySelectorAll(".video-options"));
  const subtitleButtons = view.querySelectorAll("[data-video-subtitle]");
  const speedButtons = view.querySelectorAll("[data-video-speed]");
  const subtitleTracks = new Map(Array.from(player.querySelectorAll("track[data-subtitle-key]"), (element) => [
    element.dataset.subtitleKey, element.track
  ]));
  const supportsFullscreen = document.fullscreenEnabled && typeof view.requestFullscreen === "function";
  const supportsNativeFullscreen = typeof player.webkitEnterFullscreen === "function";
  const touchPlayer = window.matchMedia("(pointer: coarse)");
  const hoveredControls = '[data-video-overlay] :is(a, button, input, summary, .video-menu):hover';
  let hideTimer;
  let draggingSlider = false;
  let saveAfterSeek = false;
  let revealOnTap = false;
  let subtitleWrite = Promise.resolve();

  function setLabel(button, label) {
    button.setAttribute("aria-label", label);
    button.title = label;
  }

  function showControls() {
    window.clearTimeout(hideTimer);
    view.classList.remove("is-idle");
    if (player.paused || player.ended || player.error || draggingSlider || menus.some((menu) => menu.open)) return;
    if (!touchPlayer.matches && view.querySelector(hoveredControls)) return;

    hideTimer = window.setTimeout(() => view.classList.add("is-idle"), 3000);
  }

  function syncPlayback() {
    const playing = !player.paused && !player.ended && !player.error;
    playIcon.hidden = playing;
    pauseIcon.hidden = !playing;
    toggle.disabled = Boolean(player.error);
    setLabel(toggle, playing ? toggle.dataset.pauseLabel : toggle.dataset.playLabel);
    showControls();
  }

  function play() {
    if (!player.error) player.play().catch(syncPlayback);
  }

  function togglePlayback() {
    if (player.paused || player.ended) play();
    else player.pause();
  }

  function canSeek() {
    return !player.error && Number.isFinite(player.duration) && player.duration > 0;
  }

  function seekTo(position) {
    if (!canSeek()) return;

    const target = Math.max(0, Math.min(player.duration, position));
    if (target === player.currentTime) return;

    saveAfterSeek = player.paused;
    player.currentTime = target;
    syncTimeline();
  }

  function seekBy(seconds) {
    seekTo(player.currentTime + seconds);
  }

  function syncPictureBounds() {
    // The video uses object-fit: contain, so the picture can be smaller than its element.
    const { clientWidth, clientHeight, videoWidth, videoHeight } = player;
    const ratio = videoHeight ? videoWidth / videoHeight : 0;
    const pictureWidth = ratio ? Math.min(clientWidth, clientHeight * ratio) : clientWidth;
    const pictureHeight = ratio ? Math.min(clientHeight, clientWidth / ratio) : clientHeight;
    view.style.setProperty("--picture-inset-x", ((clientWidth - pictureWidth) / 2) + "px");
    view.style.setProperty("--picture-inset-y", ((clientHeight - pictureHeight) / 2) + "px");
  }

  function syncTimeline() {
    const seekable = canSeek();
    timeline.disabled = !seekable;
    skipButtons.forEach((button) => { button.disabled = !seekable; });

    const duration = seekable ? player.duration : 0;
    const position = Math.min(player.currentTime, duration);
    let bufferedEnd = position;
    for (let index = 0; index < player.buffered.length; index += 1) {
      if (player.buffered.start(index) <= position && player.buffered.end(index) >= position) {
        bufferedEnd = player.buffered.end(index);
        break;
      }
    }

    timeline.max = Math.ceil(duration);
    timeline.value = Math.floor(position);
    timeline.style.setProperty("--range-fill", (duration ? 100 * position / duration : 0) + "%");
    timeline.style.setProperty("--range-buffer", (duration ? 100 * bufferedEnd / duration : 0) + "%");
    elapsed.textContent = playbackTime(position);
    durationText.textContent = seekable ? playbackTime(duration) : "–:––";
    timeline.setAttribute("aria-valuetext", elapsed.textContent);
  }

  function syncVolume() {
    const level = player.muted ? 0 : player.volume;
    volume.value = level;
    volume.style.setProperty("--range-fill", (100 * level) + "%");
    soundIcon.hidden = level === 0;
    silentIcon.hidden = level > 0;
    setLabel(mute, level === 0 ? mute.dataset.unmuteLabel : mute.dataset.muteLabel);
  }

  function toggleMute() {
    if (player.volume === 0) {
      player.volume = 1;
      player.muted = false;
    } else {
      player.muted = !player.muted;
    }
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

  toggle.addEventListener("click", togglePlayback);
  player.addEventListener("pointerdown", (event) => {
    revealOnTap = event.pointerType === "touch" && view.classList.contains("is-idle");
  });
  player.addEventListener("click", () => {
    const openMenu = menus.find((menu) => menu.open);
    if (openMenu) closeMenu(openMenu);
    else if (revealOnTap || (touchPlayer.matches && view.classList.contains("is-idle"))) showControls();
    else togglePlayback();
    revealOnTap = false;
  });
  skipButtons.forEach((button) => {
    button.addEventListener("click", () => seekBy(Number(button.dataset.videoSeek)));
  });
  timeline.addEventListener("input", () => seekTo(timeline.valueAsNumber));
  player.addEventListener("seeked", () => {
    if (saveAfterSeek && player.paused) savePausedProgress();
    saveAfterSeek = false;
  });
  mute.addEventListener("click", toggleMute);
  volume.addEventListener("input", () => {
    player.volume = volume.valueAsNumber;
    player.muted = false;
  });
  fullscreen.addEventListener("click", toggleFullscreen);
  document.addEventListener("fullscreenchange", syncFullscreen, { signal });
  player.addEventListener("webkitbeginfullscreen", syncFullscreen);
  player.addEventListener("webkitendfullscreen", syncFullscreen);

  menus.forEach((menu) => {
    menu.addEventListener("toggle", () => {
      if (menu.open) {
        menus.filter((other) => other !== menu && other.open).forEach((other) => closeMenu(other));
        const selected = menu.querySelector('[aria-pressed="true"], [aria-current="true"]');
        if (selected) focusControl(selected);
      }
      showControls();
    });
    menu.addEventListener("focusout", (event) => {
      if (menu.open && event.relatedTarget && !menu.contains(event.relatedTarget)) closeMenu(menu);
    });
  });
  subtitleButtons.forEach((button) => {
    button.addEventListener("click", () => {
      const selection = button.dataset.videoSubtitle;
      selectSubtitle(selection);
      saveSubtitlePreference(selection);
      closeMenu(button.closest("details"), true);
    });
  });
  speedButtons.forEach((button) => {
    button.addEventListener("click", () => {
      player.playbackRate = Number(button.dataset.videoSpeed);
      closeMenu(button.closest("details"), true);
    });
  });

  ["play", "playing", "pause", "ended", "error"].forEach((event) => player.addEventListener(event, syncPlayback));
  ["timeupdate", "progress", "loadedmetadata", "durationchange", "emptied", "error"].forEach((event) => {
    player.addEventListener(event, syncTimeline);
  });
  player.addEventListener("volumechange", syncVolume);
  player.addEventListener("ratechange", syncSpeed);
  player.textTracks.addEventListener("change", () => {
    const selection = syncSubtitles();
    if (player.webkitDisplayingFullscreen && subtitleTracks.size) saveSubtitlePreference(selection);
  });
  player.addEventListener("loadedmetadata", syncPictureBounds);
  player.addEventListener("resize", syncPictureBounds);
  const resizeObserver = "ResizeObserver" in window ? new ResizeObserver(syncPictureBounds) : null;
  if (resizeObserver) resizeObserver.observe(view);
  else window.addEventListener("resize", syncPictureBounds, { signal });
  view.addEventListener("click", (event) => {
    menus.filter((menu) => menu.open && !menu.contains(event.target)).forEach((menu) => closeMenu(menu));
  });
  view.addEventListener("focusin", showControls);
  view.addEventListener("pointermove", (event) => {
    if (event.pointerType !== "touch") showControls();
  });
  view.addEventListener("pointerleave", showControls);
  [timeline, volume].forEach((slider) => {
    slider.addEventListener("pointerdown", () => {
      draggingSlider = true;
      showControls();
    });
  });
  ["pointerup", "pointercancel"].forEach((event) => document.addEventListener(event, () => {
    if (!draggingSlider) return;

    draggingSlider = false;
    showControls();
  }, { signal }));

  const mediaActions = {
    MediaPlayPause: togglePlayback,
    MediaPlay: play,
    MediaPause: () => player.pause(),
    MediaRewind: () => seekBy(-10),
    MediaFastForward: () => seekBy(10)
  };
  const shortcuts = {
    k: togglePlayback,
    j: mediaActions.MediaRewind,
    l: mediaActions.MediaFastForward,
    m: toggleMute,
    f: toggleFullscreen
  };
  document.addEventListener("keydown", (event) => {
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
  syncPictureBounds();
  syncVolume();
  syncFullscreen();
  const savedSubtitle = view.dataset.savedSubtitle;
  if (savedSubtitle === "off" || subtitleTracks.has(savedSubtitle)) selectSubtitle(savedSubtitle);
  else syncSubtitles();
  syncSpeed();
  fullscreen.hidden = !supportsFullscreen && !supportsNativeFullscreen;
  view.querySelectorAll("[data-video-enhanced]").forEach((control) => { control.hidden = false; });
  player.controls = false;
  view.classList.add("is-ready");
  return () => {
    window.clearTimeout(hideTimer);
    resizeObserver?.disconnect();
  };
}
