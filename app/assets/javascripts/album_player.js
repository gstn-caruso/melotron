function initializeAlbumPlayer(session, { reload = false, sameDestinationNavigation = false } = {}) {
  const player = session.querySelector("[data-music-audio]");
  const dock = session.querySelector("[data-album-dock]");
  const fullscreen = session.querySelector("[data-album-fullscreen]");
  const canExpand = typeof fullscreen.showModal === "function";
  const expand = dock.querySelector("[data-album-expand]");
  const collapse = fullscreen.querySelector("[data-album-collapse]");
  const fullscreenAlbum = fullscreen.querySelector("[data-fullscreen-album]");
  const title = dock.querySelector("[data-audio-title]");
  const idle = dock.querySelector("[data-audio-idle]");
  const artist = dock.querySelector("[data-audio-artist]");
  const cover = dock.querySelector("[data-audio-cover]");
  const play = dock.querySelector("[data-audio-play]");
  const stop = dock.querySelector("[data-audio-stop]");
  const previous = dock.querySelector("[data-audio-previous]");
  const next = dock.querySelector("[data-audio-next]");
  const shuffle = dock.querySelector("[data-audio-shuffle]");
  const repeat = dock.querySelector("[data-audio-repeat]");
  const stopAfter = dock.querySelector("[data-audio-stop-after]");
  const seek = dock.querySelector("[data-audio-seek]");
  const positionText = dock.querySelector("[data-audio-position]");
  const durationText = dock.querySelector("[data-audio-duration]");
  const feedback = dock.querySelector("[data-player-error]");
  const loading = dock.querySelector("[data-player-loading]");
  const download = dock.querySelector("[data-download-link]");
  const queue = session.querySelector("[data-album-queue]");
  const queueToggle = dock.querySelector("[data-queue-toggle]");
  const queueClose = queue.querySelector("[data-queue-close]");
  const queueTracks = queue.querySelector("[data-queue-tracks]");
  const queueEmpty = queue.querySelector("[data-queue-empty]");
  const queueMoveHint = queue.querySelector("[data-queue-move-hint]");
  const queueCurrent = queue.querySelector("[data-queue-current]");
  const queueEntryTemplate = queue.querySelector("[data-queue-entry-template]");
  const queueStatus = session.querySelector("[data-queue-status]");
  const narrowScreen = window.matchMedia("(max-width: 760px)");
  const progress = trackPlaybackProgress(player, { feedback, loading, onListen: updateTrackListens, onStateChange: updatePlaying });
  const playbackQueue = new PlaybackQueue();
  let storage;
  try { storage = window.sessionStorage; } catch { /* browser may disable storage */ }
  const reloadSession = new MusicReloadSession({ profile: document.body?.dataset.profileId,
    pathname: () => window.location.pathname, storage });
  const movingGripSelector = "[data-queue-action='move'][aria-pressed='true']";

  let renderedTracks = [];
  let renderedCurrent;
  let noticeTimer;
  let draggedTrack;
  let dropTarget;
  let touchDrag;
  let suppressedTouchClick;
  let pageView;
  let pagePlaylistId;
  let pageTracks = new Map();
  let albumPlay;
  let fullscreenOpener;
  let queueOpener;
  let reloadingInterfaceAt;
  let lastReloadCheckpointAt = -Infinity;
  let pageIsHiding = false;

  function clearReloadCheckpoint() {
    lastReloadCheckpointAt = -Infinity;
    reloadSession.clear();
  }

  function saveReloadCheckpoint({ force = false, pagehide = false, interfaceRefresh = false } = {}) {
    const current = playbackQueue.current;
    if ((pageIsHiding && !pagehide) || session.hidden || !current || player.error || player.readyState === 0 || player.currentSrc !== player.src ||
        player.dataset.progressUrl !== current.progressUrl || !Number.isFinite(player.currentTime) || player.seeking || progress.playback.seeking() ||
        (progress.playback.readySource && !progress.playback.readySource())) return false;
    const now = Date.now();
    if (!force && now - lastReloadCheckpointAt < 5000) return false;
    // Small, tab-local checkpoints only. The larger bounded snapshot remains
    // available at pagehide without repeatedly serializing a long playlist.
    if (!pagehide && playbackQueue.length > 256) { clearReloadCheckpoint(); return false; }
    lastReloadCheckpointAt = now;
    reloadSession.save(playbackQueue.snapshot(), player.ended ? 0 : player.currentTime,
      !player.paused && !player.ended && player.readyState >= 2,
      progress.measurementFor?.(current), interfaceRefresh);
    return true;
  }

  function rememberPaused() {
    if (pageIsHiding || player.ended || !player.paused) return;
    if (saveReloadCheckpoint({ force: true })) return;
    const current = playbackQueue.current;
    // A pause during a seek or source transition must supersede a previous
    // active checkpoint, even when no new position is trustworthy yet.
    if (!current || !reloadSession.reviseCheckpoint(current, progress.measurementFor?.(current), { paused: true })) clearReloadCheckpoint();
  }

  function openFullscreen() {
    if (!canExpand || fullscreen.open) return;

    fullscreenOpener = document.activeElement;
    expand.hidden = true;
    fullscreen.append(dock, queue);
    fullscreen.showModal();
    syncQueueLayout();
  }

  function addToQueue(tracks, message, opener) {
    playbackQueue.append(tracks);
    saveReloadCheckpoint({ force: true });
    dock.hidden = false;
    session.dataset.active = "true";
    clearTimeout(noticeTimer);
    queueStatus.textContent = message;
    queueStatus.classList.remove("sr-only");
    noticeTimer = setTimeout(clearQueueStatus, 2400);
    updateOrderControls();
    if (!playbackQueue.current && queue.hidden) {
      queueOpener = opener;
      setQueueOpen(true);
      if (narrowScreen.matches) queueClose.focus();
    }
  }

  function clearQueueStatus() {
    queueStatus.classList.add("sr-only");
    queueStatus.textContent = "";
  }

  function moveQueueTrack(track, position) {
    if (!playbackQueue.move(track, position)) return;

    saveReloadCheckpoint({ force: true });
    updateOrderControls();
    clearTimeout(noticeTimer);
    queueStatus.classList.add("sr-only");
    queueStatus.textContent = queueStatus.dataset.movedLabel
      .replace(/%{(title|position)}/g, (_, field) => field === "title" ? track.title : String(position + 1));
  }

  function removeQueueTrack(track) {
    playbackQueue.remove(track);
    saveReloadCheckpoint({ force: true });
    updateOrderControls();
  }

  function isPlainClick(event) {
    return event.button === 0 && !event.metaKey && !event.ctrlKey && !event.shiftKey && !event.altKey;
  }

  function fillQueueTrack(view, track) {
    view.querySelector("[data-queue-title]").textContent = track.title;
    view.querySelector("[data-queue-artist]").textContent = track.artist;
    const image = view.querySelector("[data-queue-cover]");
    image.onerror = () => { image.hidden = true; };
    displayCover(image, track.release.cover);
  }

  function setMovingGrip(grip) {
    queueTracks.querySelector(movingGripSelector)?.setAttribute("aria-pressed", "false");
    grip?.setAttribute("aria-pressed", "true");
    queueMoveHint.hidden = !grip;
  }

  function renderQueue() {
    const upcoming = playbackQueue.upcoming();
    if (playbackQueue.current === renderedCurrent && upcoming.length === renderedTracks.length &&
        upcoming.every((track, index) => track === renderedTracks[index])) return;

    const active = document.activeElement;
    const focusedIndex = queueEntryIndex(active);
    const focusedTrack = renderedTracks[focusedIndex];
    const focusedAction = active?.dataset.queueAction;
    const moving = active?.matches(movingGripSelector);
    queueCurrent.hidden = !playbackQueue.current;
    if (playbackQueue.current) {
      fillQueueTrack(queueCurrent, playbackQueue.current);
      queueCurrent.querySelector("[data-queue-title]").href = playbackQueue.current.detailsUrl;
    }
    const entries = upcoming.map((track, index) => {
      const entry = queueEntryTemplate.content.firstElementChild.cloneNode(true);
      fillQueueTrack(entry, track);
      const trackTitleId = `album-queue-track-title-${index}`;
      entry.querySelector("[data-queue-title]").id = trackTitleId;
      entry.querySelector("[data-queue-action='move']").setAttribute("aria-describedby", `${trackTitleId} album-queue-move-hint`);
      entry.querySelector("[data-queue-action='remove']").setAttribute("aria-describedby", trackTitleId);
      return entry;
    });
    resetQueueDrag();
    queueTracks.replaceChildren(...entries);
    renderedTracks = upcoming;
    renderedCurrent = playbackQueue.current;
    queueEmpty.hidden = entries.length > 0;
    if (focusedIndex < 0) return;

    const updatedIndex = upcoming.indexOf(focusedTrack);
    const entry = entries[updatedIndex >= 0 ? updatedIndex : Math.min(focusedIndex, entries.length - 1)];
    const control = entry?.querySelector(`[data-queue-action="${focusedAction}"]`);
    if (moving) setMovingGrip(updatedIndex >= 0 ? control : undefined);
    focusControl(control || queueClose);
  }

  function syncQueueLayout() {
    const page = document.querySelector("[data-site-page]");
    if (page) page.inert = !session.hidden && !queue.hidden && !fullscreen.open && narrowScreen.matches;
  }

  function setQueueOpen(open) {
    queue.hidden = !open;
    queueToggle.setAttribute("aria-expanded", String(open));
    if (open) renderQueue();
    else {
      setMovingGrip();
      resetQueueDrag();
    }
    syncQueueLayout();
  }

  function closeQueue() {
    setQueueOpen(false);
    const target = queueOpener?.isConnected && !fullscreen.open ? queueOpener : queueToggle;
    target.focus({ preventScroll: true });
    queueOpener = undefined;
  }

  function updateOrderControls() {
    play.disabled = playbackQueue.length === 0;
    previous.disabled = !playbackQueue.current || (playbackQueue.first === playbackQueue.current && player.readyState === 0);
    next.disabled = !nextFavoriteLink() && playbackQueue.next() === undefined;
    shuffle.disabled = playbackQueue.length < 2;
    shuffle.setAttribute("aria-pressed", String(playbackQueue.shuffleEnabled));
    repeat.setAttribute("aria-pressed", String(playbackQueue.repeatMode !== "off"));
    const repeatLabel = repeat.dataset[playbackQueue.repeatMode + "Label"];
    repeat.setAttribute("aria-label", repeatLabel);
    repeat.title = repeatLabel;
    repeat.querySelector("[data-repeat-all]").hidden = playbackQueue.repeatMode === "track";
    repeat.querySelector("[data-repeat-one]").hidden = playbackQueue.repeatMode !== "track";
    if (stopAfter) {
      stopAfter.disabled = !playbackQueue.current;
      stopAfter.setAttribute("aria-pressed", String(playbackQueue.stopAfterCurrent));
      stopAfter.title = playbackQueue.stopAfterCurrent ? stopAfter.dataset.disableLabel : stopAfter.dataset.enableLabel;
    }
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

  function currentTrackMatches(track) {
    const current = playbackQueue.current;
    return current && (track.playlistEntryId ? track.playlistEntryId === current.playlistEntryId : track.streamUrl === current.streamUrl);
  }

  function currentRow() {
    if (!playbackQueue.current) return;
    for (const [row, track] of pageTracks) {
      if (currentTrackMatches(track)) return row;
    }
  }

  function updateTrackListens(url, { listen_count: count, listen_label: label }) {
    for (const row of pageTracks.keys()) {
      if (row.dataset.progressUrl !== url) continue;
      const played = row.querySelector("[data-track-played]");
      if (!played || count < Number(played.dataset.trackPlayed)) continue;
      played.dataset.trackPlayed = count;
      played.title = label;
      played.querySelector("[data-track-played-label]").textContent = label;
      const counter = played.querySelector("[data-track-listen-count]");
      counter.textContent = count;
      counter.hidden = count < 2;
      played.hidden = false;
    }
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

  function currentIsFromPage() {
    const current = playbackQueue.current;
    return current && (current.release.id === pagePlaylistId || (playbackQueue.playlistId === pagePlaylistId && !current.added));
  }

  function updatePlaying() {
    const playing = Boolean(playbackQueue.current && !player.paused && !player.ended && !player.error && player.readyState >= 2);
    const requested = Boolean(playbackQueue.current && (progress.playback.requested?.() || playing));
    const pauseLabel = dock.dataset.pauseLabel;
    const playLabel = requested ? pauseLabel : play.dataset.playLabel;
    dock.dataset.playing = String(requested);
    pageView?.toggleAttribute("data-track-playing", playing);
    queueCurrent.toggleAttribute("data-track-playing", playing);
    play.setAttribute("aria-label", playLabel);
    play.title = playLabel;
    if (albumPlay) {
      const playingOnPage = requested && currentIsFromPage();
      albumPlay.closest("[data-album-player]").dataset.playing = String(playingOnPage);
      albumPlay.querySelector("[data-play-text]").textContent = playingOnPage ? pauseLabel : albumPlay.dataset.playLabel;
    }
  }

  function displayCover(image, source) {
    if (image.getAttribute("src") === source) return;

    image.hidden = false;
    image.src = source;
  }

  function updateMetadata() {
    const current = playbackQueue.current;
    if (!current || session.hidden) return;

    showMediaMetadata({ title: current.title, artist: current.artist, album: current.release.title, cover });
  }

  function syncPageTrack() {
    pageView?.querySelectorAll("a[data-stream-url]").forEach((link) => {
      if (currentTrackMatches(link.dataset)) link.setAttribute("aria-current", "true");
      else link.removeAttribute("aria-current");
    });
    syncTrackDuration();
    updatePlaying();
  }

  function playCurrent() {
    if (player.ended) progress.restart();
    progress.playback.play();
  }

  function selectTrack(track) {
    if (!track) return;
    clearReloadCheckpoint();

    if (track === playbackQueue.current) {
      progress.restart();
      if (player.readyState > 0) player.currentTime = 0;
      updateOrderControls();
      playCurrent();
      return;
    }

    playbackQueue.select(track);
    loadTrack(track);
  }

  function loadTrack(track, { autoplay = true, recovering = false, measurement } = {}) {
    title.textContent = track.title;
    title.href = track.detailsUrl;
    title.hidden = false;
    idle.hidden = true;
    artist.textContent = track.artist;
    download.href = track.streamUrl;
    download.download = track.filename;
    fullscreenAlbum.hidden = !track.release.title;
    fullscreenAlbum.textContent = track.release.title || "";
    displayCover(cover, track.release.cover);
    // Listening history is not a bookmark for a new playback. Only this
    // exact recovered session may resume at its previously measured position.
    progress.changeSource({ ...track, resume: recovering ? track.resume : 0 }, { autoplay, recovering, measurement });
    dock.hidden = false;
    session.dataset.active = "true";
    syncPageTrack();
    syncTimeline();
    updateOrderControls();
    updateMetadata();
  }

  function startPlaylist(track, options) {
    selectTrack(playbackQueue.startPlaylist(pagePlaylistId, Array.from(pageTracks.values()), track, options));
  }

  function togglePlayback(restartPlaylist = false) {
    if (!playbackQueue.current || (restartPlaylist && player.ended && playbackQueue.next() === undefined)) {
      selectTrack(playbackQueue.first);
    } else if (!player.ended && (progress.playback.requested?.() || !player.paused)) {
      progress.playback.pause();
      rememberPaused();
    } else {
      playCurrent();
    }
  }

  function stopPlayback() {
    if (dock.hidden || session.hidden) return;

    const restoreFocus = fullscreen.open || dock.contains(document.activeElement) || queue.contains(document.activeElement);
    progress.save();
    progress.playback.stop();
    delete player.dataset.progressUrl;

    playbackQueue.clear();
    clearReloadCheckpoint();
    title.hidden = true;
    idle.hidden = false;
    artist.textContent = "";
    cover.hidden = true;
    cover.removeAttribute("src");
    dock.hidden = true;
    feedback.hidden = true;
    delete session.dataset.active;
    setQueueOpen(false);
    queueOpener = undefined;
    clearTimeout(noticeTimer);
    clearQueueStatus();
    if (fullscreen.open) fullscreen.close();
    if (navigator.mediaSession) navigator.mediaSession.metadata = null;

    syncPageTrack();
    syncTimeline();
    updateOrderControls();
    if (restoreFocus) {
      const target = albumPlay || document.querySelector(".main-nav [aria-current]") || document.getElementById("nav-search");
      target?.focus({ preventScroll: true });
    }
  }

  function previousTrack() {
    if (!playbackQueue.current) return;
    const previous = playbackQueue.previous();
    if (player.currentTime > 3 || !previous) {
      if (player.readyState > 0) player.currentTime = 0;
    } else {
      selectTrack(previous);
    }
  }

  function nextTrack() {
    const nextFavorite = nextFavoriteLink();
    if (nextFavorite) {
      playbackQueue.cancelStopAfterCurrent();
      updateOrderControls();
      nextFavorite.click();
    } else {
      const track = playbackQueue.next();
      if (track) playbackQueue.cancelStopAfterCurrent();
      selectTrack(track);
    }
  }

  function nextFavoriteLink() {
    if (playbackQueue.current && playbackQueue.playlistId === pagePlaylistId) return pageView?.querySelector("[data-favorites-next]");
  }

  function showPage(view, { video, autoplay, signal }) {
    reloadingInterfaceAt = undefined;
    pageIsHiding = false;
    pageView = view;
    if (fullscreen.open) fullscreen.close();
    session.hidden = video;
    if (video) {
      clearReloadCheckpoint();
      setQueueOpen(false);
      queueOpener = undefined;
      progress.playback.pause();
      if (navigator.mediaSession) navigator.mediaSession.metadata = null;
    }
    syncQueueLayout();

    pageTracks = new Map();
    pagePlaylistId = view?.dataset.playlistId || view?.dataset.releaseId;
    if (view) {
      view.querySelectorAll("[data-audio-track]").forEach((row) => {
        const { releaseId, releaseTitle, releaseCover } = row.closest("[data-release-id]").dataset;
        pageTracks.set(row, { ...row.dataset, release: { id: releaseId, title: releaseTitle, cover: releaseCover } });
      });
      view.querySelectorAll("[data-queue-add]").forEach((button) => {
        const row = button.closest("[data-queue-source]").querySelector("[data-audio-track]");
        const track = pageTracks.get(row);
        button.hidden = false;
        button.addEventListener("click", () => {
          const message = queueStatus.dataset.addedLabel.replace("%{title}", () => track.title);
          addToQueue([track], message, button);
        }, { signal });
      });
      const enqueueAll = view.querySelector("[data-queue-add-all]");
      if (enqueueAll) {
        enqueueAll.hidden = false;
        enqueueAll.addEventListener("click", () => {
          addToQueue(Array.from(pageTracks.values()), enqueueAll.dataset.addedLabel, enqueueAll);
        }, { signal });
      }
      const shuffleAll = view.querySelector("[data-playlist-shuffle]");
      if (shuffleAll) {
        shuffleAll.hidden = false;
        shuffleAll.addEventListener("click", () => {
          startPlaylist(undefined, { includeExtras: true, shuffle: true });
        }, { signal });
      }
    }
    albumPlay = view?.querySelector("[data-album-play]");
    syncPageTrack();
    updateMetadata();
    updateOrderControls();
    saveReloadCheckpoint({ force: true });
    if (!albumPlay) return;

    const fallback = view.querySelector("[data-album-fallback]");
    if (fallback) fallback.hidden = true;
    albumPlay.hidden = false;
    albumPlay.addEventListener("click", () => {
      if (currentIsFromPage() && (!player.ended || playbackQueue.playlistId === pagePlaylistId)) togglePlayback(true);
      else startPlaylist();
    }, { signal });
    pageTracks.forEach((track, row) => {
      if (!row.matches("a")) return;

      row.addEventListener("click", (event) => {
        if (!isPlainClick(event)) return;
        event.preventDefault();
        if (row === currentRow() && (!track.playlistEntryId || playbackQueue.playlistId === pagePlaylistId)) togglePlayback();
        else startPlaylist(track);
      }, { signal });
    });

    const start = view.querySelector("[data-start-track]");
    if (!autoplay || !start) return;

    if (start === currentRow() && (!view.hasAttribute("data-favorites-playback") || playbackQueue.playlistId === pagePlaylistId)) playCurrent();
    else startPlaylist(pageTracks.get(start));
  }

  play.addEventListener("click", () => togglePlayback());
  stop.addEventListener("click", stopPlayback);
  expand.addEventListener("click", openFullscreen);
  collapse.addEventListener("click", () => fullscreen.close());
  fullscreen.addEventListener("close", () => {
    if (fullscreen.open) return;
    fullscreen.before(dock, queue);
    expand.hidden = !canExpand;
    syncQueueLayout();
    if (fullscreenOpener?.isConnected && !dock.hidden && !session.hidden) fullscreenOpener.focus({ preventScroll: true });
  });
  previous.addEventListener("click", previousTrack);
  next.addEventListener("click", nextTrack);
  shuffle.addEventListener("click", () => {
    playbackQueue.toggleShuffle();
    saveReloadCheckpoint({ force: true });
    updateOrderControls();
  });
  repeat.addEventListener("click", () => {
    playbackQueue.cycleRepeat();
    saveReloadCheckpoint({ force: true });
    updateOrderControls();
  });

  stopAfter?.addEventListener("click", () => {
    playbackQueue.toggleStopAfterCurrent();
    saveReloadCheckpoint({ force: true });
    updateOrderControls();
  });

  seek.addEventListener("input", () => { player.currentTime = seek.valueAsNumber; });

  queueToggle.addEventListener("click", () => {
    if (!queue.hidden) {
      closeQueue();
      return;
    }
    queueOpener = queueToggle;
    setQueueOpen(true);
    focusControl(queueClose);
  });
  queueClose.addEventListener("click", closeQueue);
  narrowScreen.addEventListener("change", syncQueueLayout);

  function queueEntryIndex(element) {
    return Array.from(queueTracks.children).indexOf(element?.closest(".album-queue-entry"));
  }

  queueTracks.addEventListener("click", (event) => {
    if (event.pointerType === "touch" && event.pointerId === suppressedTouchClick) {
      suppressedTouchClick = undefined;
      event.preventDefault();
      return;
    }
    const button = event.target.closest("button[data-queue-action]");
    if (!button) return;

    const track = renderedTracks[queueEntryIndex(button)];
    switch (button.dataset.queueAction) {
      case "play": selectTrack(track); break;
      case "remove": removeQueueTrack(track); break;
      case "move":
        setMovingGrip(button.matches(movingGripSelector) ? undefined : button);
        focusControl(button);
        break;
    }
  });
  queueTracks.addEventListener("focusout", (event) => {
    if (event.target.matches(movingGripSelector)) setMovingGrip();
  });
  queueTracks.addEventListener("keydown", (event) => {
    if (!event.target.matches(movingGripSelector) || !["ArrowUp", "ArrowDown"].includes(event.key)) return;

    const index = queueEntryIndex(event.target);
    const direction = event.key === "ArrowUp" ? -1 : 1;
    event.preventDefault();
    moveQueueTrack(renderedTracks[index], index + direction);
  });

  function clearDropTarget() {
    if (dropTarget) delete dropTarget.dataset.drop;
    dropTarget = undefined;
  }

  function resetQueueDrag() {
    touchDrag = undefined;
    draggedTrack = undefined;
    clearDropTarget();
  }

  function markDropTarget(target, clientY) {
    clearDropTarget();
    if (!target || !queueTracks.contains(target)) return;

    dropTarget = target;
    const bounds = target.getBoundingClientRect();
    target.dataset.drop = clientY < bounds.top + bounds.height / 2 ? "before" : "after";
  }

  function finishQueueDrag() {
    const track = draggedTrack;
    const from = renderedTracks.indexOf(track);
    let position = dropTarget ? queueEntryIndex(dropTarget) + (dropTarget.dataset.drop === "after" ? 1 : 0) : -1;
    if (position > from) position -= 1;
    resetQueueDrag();
    if (track && position >= 0) moveQueueTrack(track, position);
  }

  queueTracks.addEventListener("dragstart", (event) => {
    if (touchDrag) { event.preventDefault(); return; }
    const grip = event.target.closest("[data-queue-action='move']");
    if (!grip) return;
    setMovingGrip();
    draggedTrack = renderedTracks[queueEntryIndex(grip)];
    event.dataTransfer.effectAllowed = "move";
    event.dataTransfer.setData("text/plain", draggedTrack.title);
  });
  queueTracks.addEventListener("dragover", (event) => {
    if (!draggedTrack) return;
    const target = event.target.closest(".album-queue-entry");
    if (!target) { clearDropTarget(); return; }

    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    markDropTarget(target, event.clientY);
  });
  queueTracks.addEventListener("dragleave", (event) => {
    if (!queueTracks.contains(event.relatedTarget)) clearDropTarget();
  });
  queueTracks.addEventListener("dragend", resetQueueDrag);
  queueTracks.addEventListener("drop", (event) => {
    if (!draggedTrack || !dropTarget) return;
    event.preventDefault();
    finishQueueDrag();
  });

  // Native HTML drag events cover the mouse, but touch cannot rely on them.
  // Capture only the grip; the rest of the queue remains normally scrollable.
  queueTracks.addEventListener("pointerdown", (event) => {
    if (event.pointerType !== "touch" || !event.isPrimary || event.button !== 0) return;
    suppressedTouchClick = undefined;
    const grip = event.target.closest("[data-queue-action='move']");
    const track = renderedTracks[queueEntryIndex(grip)];
    if (!grip || !track) return;

    touchDrag = { id: event.pointerId, track, grip, originY: event.clientY };
    grip.setPointerCapture?.(event.pointerId);
  });
  queueTracks.addEventListener("pointermove", (event) => {
    if (touchDrag?.id !== event.pointerId) return;
    if (!draggedTrack && Math.abs(event.clientY - touchDrag.originY) < 6) return;

    if (!draggedTrack) {
      setMovingGrip();
      focusControl(touchDrag.grip);
      draggedTrack = touchDrag.track;
    }
    const target = document.elementFromPoint(event.clientX, event.clientY)?.closest(".album-queue-entry");
    markDropTarget(target, event.clientY);
  });
  queueTracks.addEventListener("pointerup", (event) => {
    if (touchDrag?.id !== event.pointerId) return;
    if (!draggedTrack) { resetQueueDrag(); return; }

    suppressedTouchClick = event.pointerId;
    event.preventDefault();
    markDropTarget(document.elementFromPoint(event.clientX, event.clientY)?.closest(".album-queue-entry"), event.clientY);
    finishQueueDrag();
  });
  for (const eventName of ["pointercancel", "lostpointercapture"]) {
    queueTracks.addEventListener(eventName, (event) => {
      if (touchDrag?.id === event.pointerId) resetQueueDrag();
    });
  }

  document.addEventListener("keydown", (event) => {
    if (event.defaultPrevented || event.isComposing || !remoteBackKeys.includes(event.key)) return;
    const active = document.activeElement;
    if (!session.contains(active) && active?.closest("input, textarea, select, [contenteditable], dialog[open]")) return;

    if (!queue.hidden) {
      event.preventDefault();
      if (event.repeat) return;
      if (active?.matches(movingGripSelector)) setMovingGrip();
      else closeQueue();
    } else if (fullscreen.open) {
      event.preventDefault();
      if (!event.repeat) fullscreen.close();
    }
  }, true);

  player.addEventListener("ended", () => {
    clearReloadCheckpoint();
    updatePlaying();
    if (session.hidden) return;
    if (!playbackQueue.shouldAdvanceAfterEnd()) {
      saveReloadCheckpoint({ force: true });
      updateOrderControls();
      return;
    }
    if (playbackQueue.repeatMode === "track") selectTrack(playbackQueue.current);
    else nextTrack();
  });
  player.addEventListener("playing", () => saveReloadCheckpoint({ force: true }));
  player.addEventListener("timeupdate", () => { if (!player.paused && !player.ended) saveReloadCheckpoint(); });
  player.addEventListener("pause", rememberPaused);
  player.addEventListener("seeked", () => saveReloadCheckpoint({ force: true }));
  player.addEventListener("error", clearReloadCheckpoint);
  document.addEventListener("visibilitychange", () => {
    if (document.visibilityState === "hidden") saveReloadCheckpoint({ force: true });
  });
  ["play", "pause", "error"].forEach((event) => player.addEventListener(event, updatePlaying));
  ["timeupdate", "loadedmetadata", "durationchange"].forEach((event) => player.addEventListener(event, syncTimeline));
  player.addEventListener("loadedmetadata", () => {
    syncTrackDuration();
    updateOrderControls();
  });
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

  const recovered = reloadSession.take(reload && !session.hidden, sameDestinationNavigation && !session.hidden);
  if (recovered && playbackQueue.restore(recovered.queue)) {
    delete player.dataset.progressUrl;
    player.preload = "metadata";
    loadTrack(playbackQueue.current, { autoplay: recovered.playing, recovering: true, measurement: recovered.measurement });
  }
  window.addEventListener?.("pagehide", (event) => {
    pageIsHiding = true;
    if (event.persisted || session.hidden) { clearReloadCheckpoint(); return; }
    const refreshAge = Date.now() - reloadingInterfaceAt;
    const interfaceRefresh = refreshAge >= 0 && refreshAge <= MusicReloadSession.MAX_AGE;
    if (!saveReloadCheckpoint({ force: true, pagehide: true, interfaceRefresh }) && interfaceRefresh) {
      const current = playbackQueue.current;
      if (!current || !reloadSession.reviseCheckpoint(current, progress.measurementFor?.(current), { interfaceRefresh: true })) {
        reloadSession.save(undefined, undefined, false, undefined, true);
      }
    }
    // Some mobile browsers release the element before pagehide, or never
    // deliver that event. Keep the last still-valid checkpoint in that case;
    // STOP, source change, errors and video already cleared it synchronously.
  });
  window.addEventListener?.("pageshow", (event) => { if (event.persisted) pageIsHiding = false; });
  expand.hidden = !canExpand;
  return { showPage, arrivedFromInterfaceRefresh: reloadSession.arrivedFromInterfaceRefresh,
    willReloadInterface() { reloadingInterfaceAt = Date.now(); } };
}
