function initializeAlbumPlayer(session) {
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
  const seek = dock.querySelector("[data-audio-seek]");
  const positionText = dock.querySelector("[data-audio-position]");
  const durationText = dock.querySelector("[data-audio-duration]");
  const volume = dock.querySelector("[data-audio-volume]");
  const mute = dock.querySelector("[data-audio-mute]");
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
  const progress = trackPlaybackProgress(player, { feedback, loading, onListen: updateTrackListens });
  const repeatModes = ["off", "all", "track"];
  const movingGripSelector = "[data-queue-action='move'][aria-pressed='true']";

  let playlistId;
  let current;
  let shuffleEnabled = false;
  let repeatMode = "off";
  let order = [];
  let unshuffledOrder = [];
  let renderedTracks = [];
  let renderedCurrent;
  let noticeTimer;
  let draggedTrack;
  let dropTarget;
  let pageView;
  let pagePlaylistId;
  let pageTracks = new Map();
  let albumPlay;
  let fullscreenOpener;
  let queueOpener;

  function openFullscreen() {
    if (!canExpand || fullscreen.open) return;

    fullscreenOpener = document.activeElement;
    expand.hidden = true;
    fullscreen.append(dock, queue);
    fullscreen.showModal();
    syncQueueLayout();
  }

  function shuffled(tracks) {
    const result = [...tracks];
    for (let index = result.length - 1; index > 0; index -= 1) {
      const swapIndex = Math.floor(Math.random() * (index + 1));
      [result[index], result[swapIndex]] = [result[swapIndex], result[index]];
    }
    return result;
  }

  function trackAfterCurrent() {
    return order[order.indexOf(current) + 1] ?? (repeatMode === "all" ? order[0] : undefined);
  }

  function upcomingTracks() {
    const position = order.indexOf(current);
    const remaining = order.slice(position + 1);
    if (position > 0 && repeatMode === "all") remaining.push(...order.slice(0, position));
    return remaining;
  }

  function replaceUpcomingTracks(tracks) {
    const position = order.indexOf(current);
    if (!current) {
      order = tracks;
    } else if (repeatMode === "all") {
      const boundary = Math.max(0, tracks.length - position);
      order = [...tracks.slice(boundary), current, ...tracks.slice(0, boundary)];
    } else {
      order = [...order.slice(0, position + 1), ...tracks];
    }
  }

  function addToQueue(tracks, message, opener) {
    const added = tracks.map((track) => ({ ...track, added: true }));
    replaceUpcomingTracks([...upcomingTracks(), ...added]);
    unshuffledOrder = [...unshuffledOrder, ...added];
    dock.hidden = false;
    session.dataset.active = "true";
    clearTimeout(noticeTimer);
    queueStatus.textContent = message;
    queueStatus.classList.remove("sr-only");
    noticeTimer = setTimeout(clearQueueStatus, 2400);
    updateOrderControls();
    if (!current && queue.hidden) {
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
    const upcoming = upcomingTracks();
    const previousPosition = upcoming.indexOf(track);
    if (previousPosition < 0 || position < 0 || position >= upcoming.length || previousPosition === position) return;

    upcoming.splice(previousPosition, 1);
    upcoming.splice(position, 0, track);
    replaceUpcomingTracks(upcoming);
    unshuffledOrder = [...order];
    updateOrderControls();
  }

  function removeQueueTrack(track) {
    order = order.filter((entry) => entry !== track);
    unshuffledOrder = unshuffledOrder.filter((entry) => entry !== track);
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
    const upcoming = upcomingTracks();
    if (current === renderedCurrent && upcoming.length === renderedTracks.length &&
        upcoming.every((track, index) => track === renderedTracks[index])) return;

    const active = document.activeElement;
    const focusedIndex = queueEntryIndex(active);
    const focusedTrack = renderedTracks[focusedIndex];
    const focusedAction = active?.dataset.queueAction;
    const moving = active?.matches(movingGripSelector);
    queueCurrent.hidden = !current;
    if (current) {
      fillQueueTrack(queueCurrent, current);
      queueCurrent.querySelector("[data-queue-title]").href = current.detailsUrl;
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
    renderedCurrent = current;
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
    else setMovingGrip();
    syncQueueLayout();
  }

  function closeQueue() {
    setQueueOpen(false);
    const target = queueOpener?.isConnected && !fullscreen.open ? queueOpener : queueToggle;
    target.focus({ preventScroll: true });
    queueOpener = undefined;
  }

  function updateOrderControls() {
    play.disabled = order.length === 0;
    previous.disabled = !current || (order[0] === current && player.readyState === 0);
    next.disabled = trackAfterCurrent() === undefined;
    shuffle.disabled = order.length < 2;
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
    if (!current) return;
    for (const [row, track] of pageTracks) {
      if (track.streamUrl === current.streamUrl) return row;
    }
  }

  function updateTrackListens(url, { listen_count: count, listen_label: label }) {
    const row = Array.from(pageTracks.keys()).find((track) => track.dataset.progressUrl === url);
    const played = row?.querySelector("[data-track-played]");
    if (!played || count < Number(played.dataset.trackPlayed)) return;

    played.dataset.trackPlayed = count;
    played.title = label;
    played.querySelector("[data-track-played-label]").textContent = label;
    const counter = played.querySelector("[data-track-listen-count]");
    counter.textContent = count;
    counter.hidden = count < 2;
    played.hidden = false;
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
    return current && (current.release.id === pagePlaylistId || (playlistId === pagePlaylistId && !current.added));
  }

  function updatePlaying() {
    const playing = Boolean(current && !player.paused && !player.ended && !player.error);
    const pauseLabel = dock.dataset.pauseLabel;
    const playLabel = playing ? pauseLabel : play.dataset.playLabel;
    dock.dataset.playing = String(playing);
    pageView?.toggleAttribute("data-track-playing", playing);
    queueCurrent.toggleAttribute("data-track-playing", playing);
    play.setAttribute("aria-label", playLabel);
    play.title = playLabel;
    if (albumPlay) {
      const playingOnPage = playing && currentIsFromPage();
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
    if (!current || session.hidden) return;

    showMediaMetadata({ title: current.title, artist: current.artist, album: current.release.title, cover });
  }

  function syncPageTrack() {
    pageView?.querySelectorAll("a[data-stream-url]").forEach((link) => {
      if (link.dataset.streamUrl === current?.streamUrl) link.setAttribute("aria-current", "true");
      else link.removeAttribute("aria-current");
    });
    syncTrackDuration();
    updatePlaying();
  }

  function playCurrent() {
    if (player.ended) progress.restart();
    progress.playback.play();
  }

  function rememberPosition() {
    if (current && player.readyState > 0) {
      current.resume = player.ended ? "" : player.currentTime;
    }
  }

  function selectTrack(track) {
    if (!track) return;

    if (track === current) {
      progress.restart();
      if (player.readyState > 0) player.currentTime = 0;
      playCurrent();
      return;
    }

    rememberPosition();
    current = track;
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
    progress.changeSource(track);
    dock.hidden = false;
    session.dataset.active = "true";
    syncPageTrack();
    syncTimeline();
    updateOrderControls();
    updateMetadata();
    playCurrent();
  }

  function startPlaylist(track) {
    if (pagePlaylistId === playlistId && track) {
      const existing = order.find((entry) => !entry.added && entry.streamUrl === track.streamUrl);
      if (existing) {
        selectTrack(existing);
      } else {
        replaceUpcomingTracks([track, ...upcomingTracks()]);
        unshuffledOrder = [...order];
        selectTrack(track);
      }
      return;
    }

    const added = order.slice(order.indexOf(current) + 1).filter((entry) => entry.added);
    const playlistTracks = Array.from(pageTracks.values());
    let playlistOrder = playlistTracks;
    if (shuffleEnabled) {
      playlistOrder = shuffled(playlistTracks.filter((entry) => entry !== track));
      if (track) playlistOrder.unshift(track);
    }
    unshuffledOrder = [...playlistTracks, ...added];
    order = [...playlistOrder, ...added];
    playlistId = pagePlaylistId;
    selectTrack(track || order[0]);
  }

  function togglePlayback(restartPlaylist = false) {
    if (!current || (restartPlaylist && player.ended && trackAfterCurrent() === undefined)) {
      selectTrack(order[0]);
    } else if (player.paused || player.ended) {
      playCurrent();
    } else {
      progress.playback.pause();
    }
  }

  function stopPlayback() {
    if (dock.hidden || session.hidden) return;

    const restoreFocus = fullscreen.open || dock.contains(document.activeElement) || queue.contains(document.activeElement);
    progress.save();
    progress.playback.stop();
    delete player.dataset.progressUrl;

    playlistId = undefined;
    order = [];
    unshuffledOrder = [];
    current = undefined;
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
      const target = albumPlay || document.querySelector(".main-nav [aria-current]") || document.getElementById("nav-browse");
      target?.focus({ preventScroll: true });
    }
  }

  function previousTrack() {
    if (!current) return;
    const previous = order[order.indexOf(current) - 1];
    if (player.currentTime > 3 || !previous) {
      if (player.readyState > 0) player.currentTime = 0;
    } else {
      selectTrack(previous);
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
    pageView = view;
    if (fullscreen.open) fullscreen.close();
    session.hidden = video;
    if (video) {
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
        });
      });
      const enqueueAlbum = view.querySelector("[data-queue-add-album]");
      if (enqueueAlbum) {
        enqueueAlbum.hidden = false;
        enqueueAlbum.addEventListener("click", () => {
          addToQueue(Array.from(pageTracks.values()), enqueueAlbum.dataset.addedLabel, enqueueAlbum);
        });
      }
    }
    albumPlay = view?.querySelector("[data-album-play]");
    syncPageTrack();
    updateMetadata();
    if (!albumPlay) return;

    const fallback = view.querySelector("[data-album-fallback]");
    if (fallback) fallback.hidden = true;
    albumPlay.hidden = false;
    albumPlay.addEventListener("click", () => {
      if (currentIsFromPage() && (!player.ended || playlistId === pagePlaylistId)) togglePlayback(true);
      else startPlaylist();
    });
    pageTracks.forEach((track, row) => {
      if (!row.matches("a")) return;

      row.addEventListener("click", (event) => {
        if (!isPlainClick(event)) return;
        event.preventDefault();
        if (row === currentRow()) togglePlayback();
        else startPlaylist(track);
      });
    });

    const start = view.querySelector("[data-start-track]");
    if (!autoplay || !start) return;

    if (start === currentRow()) playCurrent();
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
    shuffleEnabled = !shuffleEnabled;
    const upcoming = upcomingTracks();
    if (shuffleEnabled) {
      unshuffledOrder = [...order];
      replaceUpcomingTracks(shuffled(upcoming));
    } else {
      const pending = new Set(upcoming);
      replaceUpcomingTracks(unshuffledOrder.filter((track) => pending.has(track)));
    }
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
    draggedTrack = undefined;
    clearDropTarget();
  }

  queueTracks.addEventListener("dragstart", (event) => {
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
    if (!target) return;

    event.preventDefault();
    event.dataTransfer.dropEffect = "move";
    clearDropTarget();
    dropTarget = target;
    const bounds = target.getBoundingClientRect();
    target.dataset.drop = event.clientY < bounds.top + bounds.height / 2 ? "before" : "after";
  });
  queueTracks.addEventListener("dragleave", (event) => {
    if (!queueTracks.contains(event.relatedTarget)) clearDropTarget();
  });
  queueTracks.addEventListener("dragend", resetQueueDrag);
  queueTracks.addEventListener("drop", (event) => {
    if (!draggedTrack || !dropTarget) return;
    event.preventDefault();

    const track = draggedTrack;
    const from = renderedTracks.indexOf(track);
    const targetIndex = queueEntryIndex(dropTarget);
    let position = targetIndex + (dropTarget.dataset.drop === "after" ? 1 : 0);
    if (position > from) position -= 1;
    resetQueueDrag();
    moveQueueTrack(track, position);
  });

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
