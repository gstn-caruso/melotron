function initializeAlbumPlayer(session) {
  const player = session.querySelector("[data-music-audio]");
  const dock = session.querySelector("[data-album-dock]");
  const fullscreen = session.querySelector("[data-album-fullscreen]");
  const canExpand = typeof fullscreen.showModal === "function";
  const expand = dock.querySelector("[data-album-expand]");
  const collapse = fullscreen.querySelector("[data-album-collapse]");
  const fullscreenAlbum = fullscreen.querySelector("[data-fullscreen-album]");
  const title = dock.querySelector("[data-audio-title]");
  const artist = dock.querySelector("[data-audio-artist]");
  const cover = dock.querySelector("[data-audio-cover]");
  const play = dock.querySelector("[data-audio-play]");
  const stop = dock.querySelector("[data-audio-stop]");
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
  const progress = trackPlaybackProgress(player, { feedback });
  const repeatModes = ["off", "album", "track"];

  let release;
  let tracks = [];
  let current = -1;
  let shuffleEnabled = false;
  let repeatMode = "off";
  let order = [];
  let page;
  let pageTracks = [];
  let albumPlay;
  let listening;
  let listeningCover;
  let fullscreenOpener;

  function openFullscreen() {
    if (!canExpand || fullscreen.open) return;

    fullscreenOpener = document.activeElement;
    setQueueOpen(false);
    expand.hidden = true;
    fullscreen.append(dock);
    fullscreen.showModal();
  }

  function setPlayOrder(anchor) {
    order = tracks.map((_, index) => index);
    if (!shuffleEnabled) return;

    order = order.filter((index) => index !== anchor);
    for (let index = order.length - 1; index > 0; index -= 1) {
      const swapIndex = Math.floor(Math.random() * (index + 1));
      [order[index], order[swapIndex]] = [order[swapIndex], order[index]];
    }
    if (anchor >= 0) order.unshift(anchor);
  }

  function trackAfterCurrent() {
    return order[order.indexOf(current) + 1] ?? (repeatMode === "album" ? order[0] : undefined);
  }

  function upcomingTracks() {
    if (current < 0) return [];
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
      name.textContent = track.title;
      const creator = document.createElement("small");
      creator.textContent = track.artist;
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
    previous.disabled = current < 0 || (order[0] === current && player.readyState === 0);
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

  function updateTimeline(position, duration) {
    seek.disabled = duration <= 0;
    seek.max = duration;
    seek.value = position;
    seek.style.setProperty("--slider-fill", (duration > 0 ? 100 * position / duration : 0) + "%");
    positionText.textContent = playbackTime(position);
    durationText.textContent = duration > 0 ? playbackTime(duration) : "–:––";
    seek.setAttribute("aria-valuetext", positionText.textContent);
  }

  function currentRow() {
    if (!page || page.dataset.releaseId !== release?.id) return;

    return pageTracks.find((row) => row.dataset.streamUrl === tracks[current]?.streamUrl);
  }

  function syncTrackDuration() {
    if (!Number.isFinite(player.duration) || player.currentSrc !== player.src) return;

    const time = currentRow()?.querySelector("[data-track-time]");
    if (time) time.textContent = playbackTime(player.duration);
  }

  function syncTimeline() {
    const duration = Number.isFinite(player.duration) && player.currentSrc === player.src ? player.duration : 0;
    updateTimeline(Math.min(player.currentTime, duration), duration);
  }

  function updatePlaying() {
    const playing = current >= 0 && !player.paused && !player.ended && !player.error;
    const pauseLabel = dock.dataset.pauseLabel;
    const playLabel = playing ? pauseLabel : play.dataset.playLabel;
    dock.dataset.playing = String(playing);
    play.setAttribute("aria-label", playLabel);
    play.title = playLabel;
    if (albumPlay) {
      const playingThisRelease = playing && page.dataset.releaseId === release.id;
      page.dataset.playing = String(playingThisRelease);
      albumPlay.querySelector("[data-play-text]").textContent = playingThisRelease ? pauseLabel : albumPlay.dataset.playLabel;
    }
  }

  function displayCover(image, source) {
    if (image.getAttribute("src") === source) return;

    image.hidden = false;
    image.src = source;
  }

  function updateMetadata() {
    if (current < 0 || session.hidden) return;

    const track = tracks[current];
    showMediaMetadata({ title: track.title, artist: track.artist, album: release.title, cover });
  }

  function syncPageTrack() {
    const row = currentRow();
    pageTracks.forEach((element) => {
      if (!element.matches("a")) return;

      if (element === row) element.setAttribute("aria-current", "true");
      else element.removeAttribute("aria-current");
    });
    syncTrackDuration();
    updatePlaying();

    if (!listening) return;
    listening.hidden = current < 0;
    if (listening.hidden) return;

    const track = tracks[current];
    const trackLink = listening.querySelector("[data-listening-track]");
    const releaseLink = listening.querySelector("[data-listening-release]");
    trackLink.textContent = track.title;
    trackLink.href = track.detailsUrl;
    listening.querySelector("[data-listening-artist]").textContent = track.artist;
    releaseLink.hidden = !release.url || page.dataset.releaseId === release.id;
    if (!releaseLink.hidden) {
      releaseLink.href = release.url;
      releaseLink.textContent = release.title;
    }
    displayCover(listeningCover, release.cover);
  }

  function playCurrent() {
    if (player.error) {
      feedback.hidden = true;
      player.load();
    }
    player.play().catch(updatePlaying);
  }

  function rememberPosition() {
    if (current >= 0 && player.readyState > 0) {
      tracks[current].resume = player.ended ? "" : player.currentTime;
    }
  }

  function selectTrack(index, resetOrder = false) {
    const track = tracks[index];
    if (!track) return;

    if (index === current) {
      if (player.readyState > 0) player.currentTime = 0;
      playCurrent();
      return;
    }

    rememberPosition();
    current = index;
    if (resetOrder) setPlayOrder(current);
    title.textContent = track.title;
    title.href = track.detailsUrl;
    artist.textContent = track.artist;
    download.href = track.streamUrl;
    download.download = track.filename;
    fullscreenAlbum.hidden = !release.title;
    fullscreenAlbum.textContent = release.title || "";
    displayCover(cover, release.cover);
    if (player.getAttribute("src") !== track.streamUrl) {
      feedback.hidden = true;
      progress.changeSource(track);
    }
    dock.hidden = false;
    session.dataset.active = "true";
    syncPageTrack();
    syncTimeline();
    updateOrderControls();
    updateMetadata();
    playCurrent();
  }

  function startRelease(index) {
    const { releaseId, releaseTitle, releaseUrl, releaseCover } = page.dataset;
    if (release?.id !== releaseId) {
      release = { id: releaseId, title: releaseTitle, url: releaseUrl, cover: releaseCover };
      tracks = pageTracks.map((row) => ({
        ...row.dataset,
        href: row.href || row.dataset.detailsUrl
      }));
      current = -1;
      setPlayOrder(index ?? -1);
    }
    selectTrack(index ?? order[0], index !== undefined);
  }

  function togglePlayback(restartAlbum = false) {
    if (restartAlbum && player.ended && trackAfterCurrent() === undefined) {
      setPlayOrder(-1);
      selectTrack(order[0]);
    } else if (player.paused || player.ended) {
      playCurrent();
    } else {
      player.pause();
    }
  }

  function stopPlayback() {
    if (current < 0 || session.hidden) return;

    const restoreFocus = fullscreen.open || dock.contains(document.activeElement);
    progress.save();
    player.pause();
    player.removeAttribute("src");
    delete player.dataset.progressUrl;
    delete player.dataset.resume;
    player.load();

    release = undefined;
    tracks = [];
    order = [];
    current = -1;
    dock.hidden = true;
    feedback.hidden = true;
    delete session.dataset.active;
    setQueueOpen(false);
    renderQueue();
    if (fullscreen.open) fullscreen.close();
    if (navigator.mediaSession) navigator.mediaSession.metadata = null;

    syncPageTrack();
    syncTimeline();
    updateOrderControls();
    if (restoreFocus) (albumPlay || document.querySelector(".brand"))?.focus({ preventScroll: true });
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

  function showPage(view, { video, autoplay }) {
    if (fullscreen.open) fullscreen.close();
    setQueueOpen(false);
    session.hidden = video;
    if (video) {
      player.pause();
      if (navigator.mediaSession) navigator.mediaSession.metadata = null;
    }

    page = view;
    pageTracks = Array.from(view?.querySelectorAll("[data-audio-track]") || []);
    albumPlay = view?.querySelector("[data-album-play]");
    listening = view?.querySelector("[data-album-listening]");
    listeningCover = listening?.querySelector("[data-listening-cover]");
    listeningCover?.addEventListener("error", (event) => { event.currentTarget.hidden = true; });
    syncPageTrack();
    updateMetadata();
    if (!albumPlay) return;

    const fallback = view.querySelector("[data-album-fallback]");
    if (fallback) fallback.hidden = true;
    albumPlay.hidden = false;
    albumPlay.addEventListener("click", () => {
      if (release?.id === view.dataset.releaseId) togglePlayback(true);
      else startRelease();
    });
    pageTracks.forEach((row, index) => {
      if (!row.matches("a")) return;

      row.addEventListener("click", (event) => {
        if (!isPlainClick(event)) return;
        event.preventDefault();
        if (row === currentRow()) togglePlayback();
        else startRelease(index);
      });
    });

    const start = pageTracks.findIndex((row) => row.hasAttribute("data-start-track"));
    if (!autoplay || start < 0) return;

    if (pageTracks[start] === currentRow()) playCurrent();
    else startRelease(start);
  }

  play.addEventListener("click", () => togglePlayback());
  stop.addEventListener("click", stopPlayback);
  expand.addEventListener("click", openFullscreen);
  collapse.addEventListener("click", () => fullscreen.close());
  fullscreen.addEventListener("close", () => {
    if (fullscreen.open) return;
    fullscreen.before(dock);
    expand.hidden = !canExpand;
    setQueueOpen(false);
    if (fullscreenOpener?.isConnected && !dock.hidden && !session.hidden) fullscreenOpener.focus({ preventScroll: true });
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
  session.addEventListener("keydown", (event) => {
    if (!remoteBackKeys.includes(event.key)) return;

    if (!queue.hidden) {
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
    const played = currentRow()?.querySelector("[data-track-played]");
    if (played) played.hidden = false;
    updatePlaying();
    if (repeatMode === "track") selectTrack(current);
    else nextTrack();
  });
  ["play", "pause", "error"].forEach((event) => player.addEventListener(event, updatePlaying));
  ["timeupdate", "loadedmetadata", "durationchange"].forEach((event) => player.addEventListener(event, syncTimeline));
  player.addEventListener("loadedmetadata", () => {
    syncTrackDuration();
    updateOrderControls();
  });
  player.addEventListener("volumechange", updateVolume);
  cover.addEventListener("load", updateMetadata);
  cover.addEventListener("error", () => {
    cover.hidden = true;
    updateMetadata();
  });

  if (navigator.mediaSession) {
    const handlers = {
      previoustrack: () => { if (!session.hidden) previousTrack(); },
      nexttrack: () => { if (!session.hidden) nextTrack(); }
    };
    for (const [action, handler] of Object.entries(handlers)) {
      try {
        navigator.mediaSession.setActionHandler(action, handler);
      } catch {
        // Some browsers expose Media Session without supporting track navigation.
      }
    }
  }

  player.hidden = true;
  expand.hidden = !canExpand;
  updateVolume();
  return { showPage };
}
