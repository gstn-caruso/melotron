function initializeAlbumPlayer(view, player, changeSource) {
  const tracks = Array.from(view.querySelectorAll("[data-audio-track]"));
  const cover = view.querySelector("[data-audio-cover]");
  const dock = view.querySelector("[data-album-dock]");
  const fullscreen = view.querySelector("[data-album-fullscreen]");
  const expand = dock.querySelector("[data-album-expand]");
  const collapse = fullscreen.querySelector("[data-album-collapse]");
  const canExpand = typeof fullscreen.showModal === "function";
  const title = dock.querySelector("[data-audio-title]");
  const artist = dock.querySelector("[data-audio-artist]");
  const album = view.querySelector("#album-title").textContent;
  const albumPlay = view.querySelector("[data-album-play]");
  const play = dock.querySelector("[data-audio-play]");
  const previous = dock.querySelector("[data-audio-previous]");
  const next = dock.querySelector("[data-audio-next]");
  const shuffle = dock.querySelector("[data-audio-shuffle]");
  const repeat = dock.querySelector("[data-audio-repeat]");
  const seek = dock.querySelector("[data-audio-seek]");
  const positionText = dock.querySelector("[data-audio-position]");
  const durationText = dock.querySelector("[data-audio-duration]");
  const volume = dock.querySelector("[data-audio-volume]");
  const mute = dock.querySelector("[data-audio-mute]");
  const feedback = dock.querySelector("[data-player-error]");
  const download = dock.querySelector("[data-download-link]");
  const queue = dock.querySelector("[data-album-queue]");
  const queueToggle = dock.querySelector("[data-queue-toggle]");
  const queueClose = dock.querySelector("[data-queue-close]");
  const queueTracks = dock.querySelector("[data-queue-tracks]");
  const queueEmpty = dock.querySelector("[data-queue-empty]");
  const canonicalOrder = tracks.map((_, index) => index);
  const repeatModes = ["off", "album", "track"];

  let current = tracks.findIndex((track) => track.hasAttribute("aria-current"));
  const directlyOpenedTrack = current >= 0;
  let shuffleEnabled = false;
  let repeatMode = "off";
  let order = canonicalOrder;
  let fullscreenOpener;

  function openFullscreen(opener) {
    if (!canExpand || fullscreen.open) return;

    fullscreenOpener = opener;
    setQueueOpen(false);
    expand.hidden = true;
    fullscreen.append(dock);
    fullscreen.showModal();
  }

  function setPlayOrder(anchor) {
    if (!shuffleEnabled) {
      order = canonicalOrder;
      return;
    }

    order = canonicalOrder.filter((index) => index !== anchor);
    for (let index = order.length - 1; index > 0; index -= 1) {
      const swapIndex = Math.floor(Math.random() * (index + 1));
      [order[index], order[swapIndex]] = [order[swapIndex], order[index]];
    }
    if (anchor >= 0) order.unshift(anchor);
  }

  function trackAfterCurrent() {
    if (current < 0) return;
    return order[order.indexOf(current) + 1] ?? (repeatMode === "album" ? order[0] : undefined);
  }

  function upcomingTracks() {
    if (current < 0) return order;
    if (repeatMode === "track") return [current];

    const position = order.indexOf(current);
    const remaining = order.slice(position + 1);
    if (repeatMode === "album") remaining.push(...order.slice(0, position + 1));
    return remaining;
  }

  function isPlainClick(event) {
    return event.button === 0 && !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey;
  }

  function renderQueue() {
    const entries = upcomingTracks().map((index) => {
      const track = tracks[index];
      const link = document.createElement("a");
      link.href = track.href;
      const name = document.createElement("strong");
      name.textContent = track.dataset.title;
      const creator = document.createElement("small");
      creator.textContent = track.dataset.artist;
      link.append(name, creator);
      link.addEventListener("click", (event) => {
        if (!isPlainClick(event)) return;
        event.preventDefault();
        setQueueOpen(false);
        queueToggle.focus();
        selectTrack(index);
      });

      const entry = document.createElement("li");
      entry.append(link);
      return entry;
    });

    if (queueTracks.contains(document.activeElement)) queueClose.focus();
    queueTracks.replaceChildren(...entries);
    queueEmpty.hidden = entries.length > 0;
  }

  function setQueueOpen(open) {
    queue.hidden = !open;
    queueToggle.setAttribute("aria-expanded", String(open));
    if (open) renderQueue();
  }

  function updateOrderControls() {
    previous.disabled = current < 0 || (order.indexOf(current) === 0 && player.readyState === 0);
    next.disabled = trackAfterCurrent() === undefined;
    shuffle.disabled = tracks.length < 2;
    shuffle.setAttribute("aria-pressed", String(shuffleEnabled));
    repeat.setAttribute("aria-pressed", String(repeatMode !== "off"));
    const repeatLabel = repeat.dataset[repeatMode + "Label"];
    repeat.setAttribute("aria-label", repeatLabel);
    repeat.title = repeatLabel;
    repeat.querySelector("[data-repeat-all]").hidden = repeatMode === "track";
    repeat.querySelector("[data-repeat-one]").hidden = repeatMode !== "track";
    if (!queue.hidden) renderQueue();
  }

  function formatTime(seconds) {
    const total = Math.floor(seconds);
    const hours = Math.floor(total / 3600);
    const minutes = Math.floor((total % 3600) / 60);
    const remainder = String(total % 60).padStart(2, "0");
    if (hours) return hours + ":" + String(minutes).padStart(2, "0") + ":" + remainder;
    return minutes + ":" + remainder;
  }

  function updateTimeline(position, duration) {
    seek.disabled = duration <= 0;
    seek.max = duration;
    seek.value = position;
    seek.style.setProperty("--slider-fill", (duration > 0 ? 100 * position / duration : 0) + "%");
    positionText.textContent = formatTime(position);
    durationText.textContent = duration > 0 ? formatTime(duration) : "–:––";
    seek.setAttribute("aria-valuetext", positionText.textContent);
  }

  function syncTimeline() {
    const duration = Number.isFinite(player.duration) ? player.duration : 0;
    updateTimeline(Math.min(player.currentTime, duration), duration);
    if (current >= 0 && duration > 0) {
      tracks[current].querySelector("[data-track-time]").textContent = formatTime(duration);
    }
  }

  function updatePlaying() {
    const playing = current >= 0 && !player.paused && !player.ended && !player.error;
    view.dataset.playing = String(playing);
    const playLabel = playing ? albumPlay.dataset.pauseLabel : play.dataset.playLabel;
    play.setAttribute("aria-label", playLabel);
    play.title = playLabel;
    albumPlay.querySelector("[data-play-text]").textContent = playing ? playLabel : albumPlay.dataset.playLabel;
  }

  function updateMetadata() {
    if (current >= 0) showMediaMetadata({ title: title.textContent, artist: artist.textContent, album, cover });
  }

  function playCurrent() {
    if (player.error) {
      feedback.hidden = true;
      player.load();
    }
    player.play().catch(() => {});
  }

  function selectTrack(index, resetOrder = false) {
    const track = tracks[index];
    if (!track) return;

    if (index === current) {
      if (player.readyState > 0) player.currentTime = 0;
      playCurrent();
      return;
    }

    if (current >= 0) {
      const lastTrack = tracks[current];
      lastTrack.removeAttribute("aria-current");
      if (player.readyState > 0) {
        lastTrack.dataset.resume = player.ended ? "" : player.currentTime;
      }
    }

    current = index;
    if (resetOrder) setPlayOrder(current);
    track.setAttribute("aria-current", "true");
    title.textContent = track.dataset.title;
    title.href = track.dataset.detailsUrl;
    artist.textContent = track.dataset.artist;
    download.href = track.dataset.streamUrl;
    download.download = track.dataset.filename;
    feedback.hidden = true;
    if (directlyOpenedTrack) {
      history.replaceState(null, "", track.href);
      document.title = track.dataset.title + " · Melotron";
    }
    changeSource(track.dataset);
    updateTimeline(0, 0);
    updateOrderControls();
    updateMetadata();
    playCurrent();
  }

  function togglePlayback(opener, restartAlbum = false) {
    if (current < 0 || (restartAlbum && player.ended && trackAfterCurrent() === undefined)) {
      if (player.ended) setPlayOrder(-1);
      selectTrack(order[0]);
    } else if (player.paused || player.ended) {
      playCurrent();
    } else {
      player.pause();
      return;
    }
    openFullscreen(opener);
  }

  function previousTrack() {
    if (current < 0) return;
    const previousIndex = order[order.indexOf(current) - 1];
    if (player.currentTime > 3 || previousIndex === undefined) {
      if (player.readyState > 0) player.currentTime = 0;
    } else {
      selectTrack(previousIndex);
    }
  }

  function nextTrack() {
    selectTrack(trackAfterCurrent());
  }

  function updateVolume() {
    const level = player.muted ? 0 : player.volume;
    volume.value = level;
    volume.style.setProperty("--slider-fill", (level * 100) + "%");
    mute.setAttribute("aria-pressed", String(level === 0));
    mute.querySelector("[data-volume-on]").hidden = level === 0;
    mute.querySelector("[data-volume-off]").hidden = level !== 0;
  }

  tracks.forEach((track, index) => track.addEventListener("click", (event) => {
    if (!isPlainClick(event)) return;
    event.preventDefault();
    if (index === current) {
      togglePlayback(track);
    } else {
      selectTrack(index, true);
      openFullscreen(track);
    }
  }));

  albumPlay.addEventListener("click", () => togglePlayback(albumPlay, true));
  play.addEventListener("click", () => togglePlayback(play));
  expand.addEventListener("click", () => openFullscreen(expand));
  collapse.addEventListener("click", () => fullscreen.close());
  fullscreen.addEventListener("close", () => {
    if (fullscreen.open) return;
    fullscreen.before(dock);
    expand.hidden = false;
    setQueueOpen(false);
    (fullscreenOpener || expand).focus({ preventScroll: true });
  });
  previous.addEventListener("click", previousTrack);
  next.addEventListener("click", nextTrack);
  shuffle.addEventListener("click", () => {
    shuffleEnabled = !shuffleEnabled;
    setPlayOrder(current);
    updateOrderControls();
  });
  repeat.addEventListener("click", () => {
    repeatMode = repeatModes[(repeatModes.indexOf(repeatMode) + 1) % repeatModes.length];
    updateOrderControls();
  });

  seek.addEventListener("input", () => { player.currentTime = seek.valueAsNumber; });
  volume.addEventListener("input", () => {
    player.volume = volume.valueAsNumber;
    player.muted = false;
    updateVolume();
  });
  mute.addEventListener("click", () => {
    if (player.volume === 0) {
      player.volume = 1;
      player.muted = false;
    } else {
      player.muted = !player.muted;
    }
  });

  queueToggle.addEventListener("click", () => {
    setQueueOpen(queue.hidden);
    if (!queue.hidden) queueClose.focus();
  });
  queueClose.addEventListener("click", () => {
    setQueueOpen(false);
    queueToggle.focus();
  });
  view.addEventListener("keydown", (event) => {
    if (!remoteBackKeys.includes(event.key)) return;

    if (!queue.hidden && (fullscreen.open || dock.contains(event.target))) {
      event.preventDefault();
      if (event.repeat) return;
      setQueueOpen(false);
      queueToggle.focus();
    } else if (fullscreen.open) {
      event.preventDefault();
      if (!event.repeat) fullscreen.close();
    }
  });

  player.addEventListener("ended", () => {
    tracks[current].querySelector("[data-track-played]").hidden = false;
    updatePlaying();
    if (repeatMode === "track") {
      selectTrack(current);
    } else {
      nextTrack();
    }
  });
  ["play", "pause", "error"].forEach((event) => player.addEventListener(event, updatePlaying));
  ["timeupdate", "loadedmetadata", "durationchange"].forEach((event) => player.addEventListener(event, syncTimeline));
  player.addEventListener("loadedmetadata", updateOrderControls);
  player.addEventListener("volumechange", updateVolume);
  cover.addEventListener("load", updateMetadata);

  if (navigator.mediaSession) {
    const handlers = { previoustrack: previousTrack, nexttrack: nextTrack };
    for (const [action, handler] of Object.entries(handlers)) {
      try {
        navigator.mediaSession.setActionHandler(action, handler);
      } catch {
        // Some browsers expose Media Session without supporting track navigation.
      }
    }
  }

  updateOrderControls();
  updatePlaying();
  syncTimeline();
  updateVolume();
  updateMetadata();
  view.querySelector("[data-album-fallback]").hidden = true;
  albumPlay.hidden = false;
  player.hidden = true;
  dock.hidden = false;
  expand.hidden = !canExpand;
  view.classList.add("is-player-ready");
  if (directlyOpenedTrack) openFullscreen();
}
