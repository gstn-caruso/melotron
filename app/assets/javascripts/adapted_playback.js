function createMediaPlayback(player, { feedback, loading, seekFrame, signal } = {}) {
  const MediaSourceClass = window.MediaSource || window.ManagedMediaSource;
  let request;
  let active;
  let description;
  let candidates = [];
  let selection;
  let wantsPlayback = false;
  let failed = false;
  let pendingSeek;
  const video = player.tagName === "VIDEO";
  const loadingText = loading?.textContent;

  function closeSource() {
    active?.controller.abort();
    active = null;
    player.pause();
    const currentUrl = player.getAttribute("src");
    if (currentUrl?.startsWith("blob:")) URL.revokeObjectURL(currentUrl);
    player.removeAttribute("src");
    player.load();
  }

  function stop() {
    finishSeek(false);
    request?.abort();
    closeSource();
    if (loading) loading.hidden = true;
    if (feedback) feedback.hidden = true;
  }

  function play() {
    wantsPlayback = true;
    if (failed && selection) return load(selection.url, { ...selection, autoplay: true });
    if (player.getAttribute("src")) player.play().catch(() => {});
  }

  function pause() {
    wantsPlayback = false;
    player.pause();
  }

  function load(url, { position = 0, autoplay = true, originalUrl } = {}) {
    stop();
    wantsPlayback = autoplay;
    selection = { url, position, originalUrl };
    failed = false;
    const controller = new AbortController();
    request = controller;

    fetch(url, { signal: controller.signal }).then((response) => {
      if (!response.ok) throw new Error("Playback metadata unavailable");
      return response.json();
    }).then((metadata) => {
      if (controller.signal.aborted) return;

      description = metadata;
      candidates = metadata.variants.filter((variant) => variant.direct
        ? player.canPlayType(variant.type)
        : MediaSourceClass?.isTypeSupported(variant.type));
      if (!MediaSourceClass) {
        const native = metadata.variants.find((variant) => !variant.direct && player.canPlayType(variant.type));
        if (native) candidates.push({ ...native, native: true });
      }
      nextSource(position);
    }).catch(() => {
      if (controller.signal.aborted) return;

      description = {};
      candidates = originalUrl ? [{ url: originalUrl, direct: true }] : [];
      nextSource(position);
    });
  }

  function nextSource(position) {
    closeSource();
    const variant = candidates.shift();
    if (!variant) {
      failed = true;
      selection.position = position;
      if (loading) loading.hidden = true;
      if (feedback) feedback.hidden = false;
      finishSeek(false);
      return;
    }
    openSource(variant, position);
  }

  function openSource(variant, position) {
    if (!variant.direct && description.duration) {
      position = Math.min(position, Math.max(0, description.duration - 0.1));
    }
    const controller = new AbortController();
    const { signal: sourceSignal } = controller;
    const source = { controller, variant, position, awaitingStart: true };
    active = source;
    if (pendingSeek) {
      resetSeekFrame(pendingSeek);
      pendingSeek.source = source;
      pendingSeek.restarted = true;
    }
    const onError = () => {
      if (sourceSignal.aborted) return;
      nextSource(pendingSeek?.position ?? (source.awaitingStart ? position : player.currentTime));
    };
    player.addEventListener("error", onError, { signal: sourceSignal });
    player.addEventListener("loadeddata", () => {
      if (loading && !pendingSeek) loading.hidden = true;
    }, { once: true, signal: sourceSignal });
    if (loading) loading.hidden = !pendingSeek && variant.direct;

    if (variant.direct || variant.native) {
      const url = new URL(variant.url, location.href);
      if (variant.native && position > 0) url.searchParams.set("inicio", position);
      player.addEventListener("loadedmetadata", () => {
        if (variant.direct && position > 0 && Number.isFinite(player.duration) && (position < player.duration || pendingSeek)) {
          source.startedAt = Math.min(player.duration, position);
          player.currentTime = source.startedAt;
        } else {
          source.startedAt = player.currentTime;
        }
        source.awaitingStart = false;
      }, { once: true, signal: sourceSignal });
      player.src = url.href;
    } else {
      const mediaSource = new MediaSourceClass();
      if (MediaSourceClass === window.ManagedMediaSource) player.disableRemotePlayback = true;
      mediaSource.addEventListener("sourceopen", () => {
        appendAdaptedMedia(mediaSource, source, player, description.duration).catch(onError);
      }, { once: true, signal: sourceSignal });
      player.src = URL.createObjectURL(mediaSource);
    }
    if (pendingSeek) watchSeekFrame(pendingSeek);
    if (wantsPlayback) play();
  }

  function restoreVolume() {
    if (player.volume !== 1) player.volume = 1;
    if (player.muted) player.muted = false;
  }

  restoreVolume();
  player.addEventListener("volumechange", restoreVolume, { signal });
  function bufferedAt(position) {
    for (let range = 0; range < player.buffered.length; range += 1) {
      if (position >= player.buffered.start(range) - 0.1 && position <= player.buffered.end(range)) return true;
    }
    return false;
  }

  function timeline() {
    if (pendingSeek) return { position: pendingSeek.position, duration: pendingSeek.duration };
    if (player.error || !Number.isFinite(player.duration) || player.duration <= 0) return { position: 0, duration: 0 };
    return { position: player.currentTime, duration: player.duration };
  }

  function restartAt(position) {
    const { variant } = active;
    closeSource();
    openSource(variant, position);
  }

  function seek(position) {
    const { duration, position: current } = timeline();
    if (!active || !duration || !Number.isFinite(position)) return false;
    const target = Math.max(0, Math.min(duration, position));
    if (target === current) return false;
    if (!pendingSeek && !active.awaitingStart) wantsPlayback = !player.paused;
    beginSeek(target, duration);
    if (active.awaitingStart || (!active.variant.direct && !active.variant.native && !bufferedAt(target))) {
      restartAt(target);
    } else {
      try {
        player.currentTime = target;
        watchSeekFrame(pendingSeek);
      } catch {
        finishSeek(false);
        return false;
      }
    }
    return true;
  }

  function showSeekIndicator(visible) {
    if (video) player.toggleAttribute("data-video-seeking", visible);
    if (loading) {
      loading.hidden = !visible;
      if (video) loading.textContent = visible ? loading.dataset.seekLabel || loadingText : loadingText;
    }
  }

  function clearHeldFrame() {
    if (!seekFrame) return;
    seekFrame.hidden = true;
    seekFrame.width = 0;
    seekFrame.height = 0;
  }

  function holdVisibleFrame() {
    if (!seekFrame || player.readyState < 2 || player.seeking || player.currentSrc !== player.src ||
        !player.videoWidth || !player.videoHeight) return;

    // Only a decoded frame from the local media origin. This canvas is
    // ephemeral; never read back, encode or transmit its pixels.
    try {
      if (new URL(player.currentSrc, location.href).origin !== new URL(location.href).origin) return;
      const width = player.videoWidth, height = player.videoHeight;
      const maxPixels = 1920 * 1080;
      const scale = Math.min(1, 1920 / Math.max(width, height), Math.sqrt(maxPixels / (width * height)));
      seekFrame.width = Math.max(1, Math.floor(width * scale));
      seekFrame.height = Math.max(1, Math.floor(height * scale));
      const context = seekFrame.getContext("2d", { alpha: false });
      if (!context) { clearHeldFrame(); return; }
      context.drawImage(player, 0, 0, seekFrame.width, seekFrame.height);
      seekFrame.hidden = false;
    } catch {
      clearHeldFrame();
    }
  }

  function beginSeek(position, duration) {
    if (pendingSeek) resetSeekFrame(pendingSeek);
    else if (video) holdVisibleFrame();
    pendingSeek = { position, duration, source: active };
    if (video) showSeekIndicator(true);
  }

  function resetSeekFrame(seek) {
    if (seek.frameRequest !== undefined) player.cancelVideoFrameCallback?.(seek.frameRequest);
    clearTimeout(seek.frameTimeout);
    seek.frameRequest = undefined;
    seek.frameTimeout = undefined;
    seek.ready = false;
    seek.frameTime = undefined;
  }

  function finishSeek(completed) {
    if (!pendingSeek) return;
    resetSeekFrame(pendingSeek);
    pendingSeek = undefined;
    clearHeldFrame();
    showSeekIndicator(false);
    player.dispatchEvent(new CustomEvent("playback-seek-finished", { detail: { completed } }));
  }

  function currentSeekSource(seek) {
    return pendingSeek === seek && seek.source === active && !active.awaitingStart &&
      player.currentSrc === player.src && player.readyState >= 2 && !player.seeking;
  }

  function seekTarget(seek) {
    return seek.restarted ? (active.startedAt ?? seek.position) : seek.position;
  }

  function watchSeekFrame(seek) {
    if (!video || typeof player.requestVideoFrameCallback !== "function" || seek.frameRequest !== undefined) return;
    const source = seek.source;
    seek.frameRequest = player.requestVideoFrameCallback((_, frame) => {
      if (pendingSeek !== seek || seek.source !== source) return;
      seek.frameRequest = undefined;
      if (player.currentSrc === player.src && !active.awaitingStart) {
        seek.frameTime = frame.mediaTime;
        settleSeek();
      }
      if (pendingSeek === seek) watchSeekFrame(seek);
    });
  }

  function settleSeek() {
    const seek = pendingSeek;
    if (!seek || !currentSeekSource(seek)) return;
    const expected = seekTarget(seek);
    if (!seek.ready && Math.abs(player.currentTime - expected) > 0.75) return;
    seek.ready = true;
    if (!video || typeof player.requestVideoFrameCallback !== "function" ||
        (Number.isFinite(seek.frameTime) && seek.frameTime >= expected - 0.2 &&
          Math.abs(seek.frameTime - player.currentTime) <= 0.5)) {
      finishSeek(true);
    } else if (seek.frameTimeout === undefined) {
      // Some paused/occluded video elements do not report another compositor
      // frame. Only after the actual source has reached the target, release
      // the mask after a bounded wait rather than keeping a paused film black.
      seek.frameTimeout = setTimeout(() => {
        seek.frameTimeout = undefined;
        if (currentSeekSource(seek) && player.currentTime >= seekTarget(seek) - 0.2) finishSeek(true);
      }, 600);
    }
  }

  ["seeked", "loadeddata", "canplay", "timeupdate"].forEach((event) => player.addEventListener(event, settleSeek, { signal }));

  // Native controls (e.g. browser fullscreen) may still request a seek directly.
  player.addEventListener("seeking", () => {
    if (!active || active.variant.direct || active.variant.native || active.awaitingStart) return;
    const position = player.currentTime;
    if (bufferedAt(position)) return;

    if (!pendingSeek && Number.isFinite(player.duration) && player.duration > 0) {
      wantsPlayback = !player.paused;
      beginSeek(position, player.duration);
    }
    restartAt(position);
  }, { signal });
  signal?.addEventListener("abort", stop, { once: true });
  return { load, play, pause, stop, seek, timeline, seeking: () => Boolean(pendingSeek) };
}

async function appendAdaptedMedia(mediaSource, source, player, duration) {
  const { variant, position, controller } = source;
  const { signal } = controller;
  const buffer = mediaSource.addSourceBuffer(variant.type);
  if (duration) mediaSource.duration = duration;
  const url = new URL(variant.url, location.href);
  if (position > 0) url.searchParams.set("inicio", position);
  const response = await fetch(url, { signal });
  signal.throwIfAborted();
  if (!response.ok || !response.body) throw new Error("Adapted stream unavailable");
  buffer.timestampOffset = Number(response.headers.get("X-Media-Start") ?? position);
  const reader = response.body.getReader();
  try {
    while (!signal.aborted) {
      const { value, done } = await reader.read();
      if (done) break;
      await updateMediaBuffer(buffer, signal, () => buffer.appendBuffer(value));
      signal.throwIfAborted();
      if (!buffer.buffered.length) continue;

      const bufferedEnd = buffer.buffered.end(buffer.buffered.length - 1);
      if (source.awaitingStart && bufferedEnd > position) {
        source.startedAt = Math.max(position, buffer.buffered.start(0));
        player.currentTime = source.startedAt;
        source.awaitingStart = false;
      }
      while (!signal.aborted && !source.awaitingStart && bufferedEnd > player.currentTime + 30) {
        await new Promise((resolve) => setTimeout(resolve, 250));
      }
      const discardBefore = player.currentTime - 20;
      if (!signal.aborted && buffer.buffered.length && discardBefore > buffer.buffered.start(0) + 10) {
        await updateMediaBuffer(buffer, signal, () => buffer.remove(0, discardBefore));
      }
    }
    if (!signal.aborted && mediaSource.readyState === "open") {
      if (source.awaitingStart) throw new Error("Adapted stream contained no playable data");
      mediaSource.endOfStream();
    }
  } finally {
    reader.releaseLock();
  }
}

function updateMediaBuffer(buffer, signal, update) {
  return new Promise((resolve, reject) => {
    signal.throwIfAborted();
    const listeners = new AbortController();
    const finish = (error) => {
      listeners.abort();
      if (error) reject(error);
      else resolve();
    };
    signal.addEventListener("abort", () => finish(signal.reason), { signal: listeners.signal });
    buffer.addEventListener("updateend", () => finish(), { signal: listeners.signal });
    buffer.addEventListener("error", () => finish(new Error("Cannot decode adapted stream")), { signal: listeners.signal });
    try {
      update();
    } catch (error) {
      finish(error);
    }
  });
}
