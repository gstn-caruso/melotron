function createMediaPlayback(player, { feedback, loading, signal } = {}) {
  const MediaSourceClass = window.MediaSource || window.ManagedMediaSource;
  let request;
  let active;
  let description;
  let candidates = [];
  let selection;
  let wantsPlayback = false;
  let failed = false;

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
    const onError = () => {
      if (sourceSignal.aborted) return;
      nextSource(source.awaitingStart ? position : player.currentTime);
    };
    player.addEventListener("error", onError, { signal: sourceSignal });
    player.addEventListener("loadeddata", () => {
      if (loading) loading.hidden = true;
    }, { once: true, signal: sourceSignal });
    if (loading) loading.hidden = variant.direct;

    if (variant.direct || variant.native) {
      const url = new URL(variant.url, location.href);
      if (variant.native && position > 0) url.searchParams.set("inicio", position);
      player.addEventListener("loadedmetadata", () => {
        if (variant.direct && position > 0 && position < player.duration) player.currentTime = position;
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
    if (wantsPlayback) play();
  }

  function restoreVolume() {
    if (player.volume !== 1) player.volume = 1;
    if (player.muted) player.muted = false;
  }

  restoreVolume();
  player.addEventListener("volumechange", restoreVolume, { signal });
  player.addEventListener("seeking", () => {
    if (!active || active.variant.direct || active.variant.native || active.awaitingStart) return;

    const position = player.currentTime;
    for (let range = 0; range < player.buffered.length; range += 1) {
      if (position >= player.buffered.start(range) - 0.1 && position <= player.buffered.end(range)) return;
    }
    const { variant } = active;
    wantsPlayback = !player.paused;
    closeSource();
    openSource(variant, position);
  }, { signal });
  signal?.addEventListener("abort", stop, { once: true });
  return { load, play, pause, stop };
}

async function appendAdaptedMedia(mediaSource, source, player, duration) {
  const { variant, position, controller } = source;
  const { signal } = controller;
  const buffer = mediaSource.addSourceBuffer(variant.type);
  if (duration) mediaSource.duration = duration;
  const url = new URL(variant.url, location.href);
  if (position > 0) url.searchParams.set("inicio", position);
  const response = await fetch(url, { signal });
  if (!response.ok || !response.body) throw new Error("Adapted stream unavailable");
  buffer.timestampOffset = Number(response.headers.get("X-Media-Start") ?? position);
  const reader = response.body.getReader();
  try {
    while (!signal.aborted) {
      const { value, done } = await reader.read();
      if (done) break;
      await updateMediaBuffer(buffer, signal, () => buffer.appendBuffer(value));
      if (!buffer.buffered.length) continue;

      const bufferedEnd = buffer.buffered.end(buffer.buffered.length - 1);
      if (source.awaitingStart && bufferedEnd > position) {
        player.currentTime = Math.max(position, buffer.buffered.start(0));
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
