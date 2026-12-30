class PlaybackQueue {
  #current;
  #playlistId;
  #order = [];
  #unshuffledOrder = [];
  #shuffleEnabled = false;
  #repeatMode = "off";
  #stopAfterCurrent = false;
  #random;

  constructor({ random = Math.random } = {}) {
    this.#random = random;
  }

  get current() { return this.#current; }
  get playlistId() { return this.#playlistId; }
  get length() { return this.#order.length; }
  get first() { return this.#order[0]; }
  get shuffleEnabled() { return this.#shuffleEnabled; }
  get repeatMode() { return this.#repeatMode; }
  get stopAfterCurrent() { return this.#stopAfterCurrent; }

  next() {
    return this.#order[this.#order.indexOf(this.#current) + 1] ??
      (this.#repeatMode === "all" ? this.first : undefined);
  }

  previous() {
    return this.#order[this.#order.indexOf(this.#current) - 1];
  }

  upcoming() {
    const position = this.#order.indexOf(this.#current);
    const remaining = this.#order.slice(position + 1);
    if (position > 0 && this.#repeatMode === "all") remaining.push(...this.#order.slice(0, position));
    return remaining;
  }

  select(track) {
    if (track !== this.#current) this.cancelStopAfterCurrent();
    this.#current = track;
  }

  toggleStopAfterCurrent() {
    this.#stopAfterCurrent = Boolean(this.#current) && !this.#stopAfterCurrent;
    return this.#stopAfterCurrent;
  }

  cancelStopAfterCurrent() {
    this.#stopAfterCurrent = false;
  }

  shouldAdvanceAfterEnd() {
    if (!this.#stopAfterCurrent) return true;
    this.cancelStopAfterCurrent();
    return false;
  }

  startPlaylist(id, tracks, track, { includeExtras = false, shuffle = false } = {}) {
    if (shuffle) this.#shuffleEnabled = true;
    if (id === this.#playlistId && track) {
      const existing = this.#order.find((entry) => !entry.added && (track.playlistEntryId
        ? entry.playlistEntryId === track.playlistEntryId : entry.streamUrl === track.streamUrl));
      if (existing) return existing;

      this.#replaceUpcoming([track, ...this.upcoming()]);
      this.#unshuffledOrder = [...this.#order];
      return track;
    }

    const added = this.upcoming().filter((entry) => entry.added);
    const playlistTracks = tracks.filter((entry) => includeExtras || !entry.playlistExtra);
    let playlistOrder = playlistTracks;
    if (this.#shuffleEnabled) {
      playlistOrder = this.#shuffled(playlistTracks.filter((entry) => entry !== track));
      if (track) playlistOrder.unshift(track);
    }
    this.#unshuffledOrder = [...playlistTracks, ...added];
    this.#order = [...playlistOrder, ...added];
    this.#playlistId = id;
    return track || this.first;
  }

  append(tracks) {
    const added = tracks.map((track) => ({ ...track, added: true }));
    this.#replaceUpcoming([...this.upcoming(), ...added]);
    this.#unshuffledOrder = [...this.#unshuffledOrder, ...added];
  }

  move(track, position) {
    const upcoming = this.upcoming();
    const previousPosition = upcoming.indexOf(track);
    if (previousPosition < 0 || position < 0 || position >= upcoming.length || previousPosition === position) return false;

    upcoming.splice(previousPosition, 1);
    upcoming.splice(position, 0, track);
    this.#replaceUpcoming(upcoming);
    this.#unshuffledOrder = [...this.#order];
    return true;
  }

  remove(track) {
    this.#order = this.#order.filter((entry) => entry !== track);
    this.#unshuffledOrder = this.#unshuffledOrder.filter((entry) => entry !== track);
  }

  toggleShuffle() {
    this.#shuffleEnabled = !this.#shuffleEnabled;
    const upcoming = this.upcoming();
    if (this.#shuffleEnabled) {
      this.#unshuffledOrder = [...this.#order];
      this.#replaceUpcoming(this.#shuffled(upcoming));
    } else {
      const pending = new Set(upcoming);
      this.#replaceUpcoming(this.#unshuffledOrder.filter((track) => pending.has(track)));
    }
  }

  cycleRepeat() {
    const modes = ["off", "all", "track"];
    this.#repeatMode = modes[(modes.indexOf(this.#repeatMode) + 1) % modes.length];
  }

  clear() {
    this.#playlistId = undefined;
    this.#order = [];
    this.#unshuffledOrder = [];
    this.#current = undefined;
    this.cancelStopAfterCurrent();
  }

  snapshot() {
    const positions = new Map(this.#order.map((track, index) => [track, index]));
    const indices = this.#unshuffledOrder.map((track) => positions.get(track)).filter((index) => index !== undefined);
    const unshuffled = Array.from(new Set([...indices, ...this.#order.keys()]));
    return { tracks: [...this.#order], current: this.#order.indexOf(this.#current), unshuffled,
      playlistId: this.#playlistId, shuffle: this.#shuffleEnabled, repeat: this.#repeatMode, stopAfter: this.#stopAfterCurrent };
  }

  restore(snapshot) {
    const { tracks, current, unshuffled, playlistId, shuffle, repeat, stopAfter } = snapshot;
    if (!Array.isArray(tracks) || !tracks.length || !Number.isInteger(current) || current < 0 || current >= tracks.length ||
        !Array.isArray(unshuffled) || unshuffled.length !== tracks.length || new Set(unshuffled).size !== tracks.length ||
        !unshuffled.every((index) => Number.isInteger(index) && index >= 0 && index < tracks.length) ||
        !["off", "all", "track"].includes(repeat) || typeof shuffle !== "boolean" || typeof stopAfter !== "boolean") return false;
    this.#order = [...tracks];
    this.#unshuffledOrder = unshuffled.map((index) => this.#order[index]);
    this.#current = this.#order[current];
    this.#playlistId = playlistId;
    this.#shuffleEnabled = shuffle;
    this.#repeatMode = repeat;
    this.#stopAfterCurrent = stopAfter;
    return true;
  }

  #replaceUpcoming(tracks) {
    const position = this.#order.indexOf(this.#current);
    if (!this.#current) {
      this.#order = tracks;
    } else if (this.#repeatMode === "all") {
      const boundary = Math.max(0, tracks.length - position);
      this.#order = [...tracks.slice(boundary), this.#current, ...tracks.slice(0, boundary)];
    } else {
      this.#order = [...this.#order.slice(0, position + 1), ...tracks];
    }
  }

  #shuffled(tracks) {
    const result = [...tracks];
    for (let index = result.length - 1; index > 0; index -= 1) {
      const swapIndex = Math.floor(this.#random() * (index + 1));
      [result[index], result[swapIndex]] = [result[swapIndex], result[index]];
    }
    return result;
  }
}

// A transient tab-local handoff, consumed on hard reload only. Keep catalog
// identities rather than actual streaming/credential-bearing URLs. No history.
class MusicReloadSession {
  static key = "melotron:music-reload";
  static MAX_AGE = 120000;
  static MAX_TRACKS = 2000;
  static MAX_BYTES = 512000;

  constructor({ profile, pathname, storage, clock = Date.now }) {
    this.profile = profile;
    this.pathname = pathname;
    this.storage = storage;
    this.clock = clock;
  }

  clear() {
    try { this.storage?.removeItem(MusicReloadSession.key); } catch { /* optional recovery */ }
  }

  save(snapshot, position, playing, measurement, interfaceRefresh = false) {
    this.clear();
    if (!this.profile) return;
    const intent = { profile: this.profile, pathname: this.pathname(), time: this.clock(), interfaceRefresh: interfaceRefresh === true };
    // An explicit interface refresh still suppresses route autoplay after STOP
    // or an unavailable/oversized queue. Keep this tiny marker even if the
    // recoverable audio snapshot cannot be written or validated.
    if (intent.interfaceRefresh) this.store(intent);
    if (!Number.isFinite(position) || position < 0 || !Number.isInteger(snapshot?.current) || snapshot.current < 0 ||
        !Array.isArray(snapshot.tracks) || snapshot.current >= snapshot.tracks.length || snapshot.tracks.length > MusicReloadSession.MAX_TRACKS) return;
    const tracks = snapshot.tracks.map((track) => this.encodeTrack(track));
    if (tracks.some((track) => !track)) return;
    this.store({ ...intent, queue: { ...snapshot, tracks }, position, playing: playing === true,
      measurement: measurement?.trackId === tracks[snapshot.current]?.id ? measurement : undefined });
  }

  store(envelope) {
    try {
      const value = JSON.stringify(envelope);
      if (this.storage && value.length <= MusicReloadSession.MAX_BYTES) {
        this.storage.setItem(MusicReloadSession.key, value);
        return true;
      }
    } catch { /* optional recovery; an already-written intent survives */ }
    return false;
  }

  read() {
    try {
      const raw = this.storage?.getItem(MusicReloadSession.key);
      if (raw && raw.length <= MusicReloadSession.MAX_BYTES) return JSON.parse(raw);
    } catch { /* invalid or unavailable storage */ }
  }

  currentScope(envelope, allowLegacyAlbum = false) {
    if (!this.profile || envelope?.profile !== this.profile || !this.samePage(envelope.pathname, allowLegacyAlbum) || !Number.isFinite(envelope.time)) return false;
    const age = this.clock() - envelope.time;
    return age >= 0 && age <= MusicReloadSession.MAX_AGE;
  }

  // Only alter intent of an already validated, recent observation of this
  // exact occurrence and measured session. Never refresh its timestamp or
  // fabricate coverage/position from a paused or tearing-down element.
  reviseCheckpoint(track, measurement, { paused = false, interfaceRefresh = false } = {}) {
    const envelope = this.read();
    if (!this.currentScope(envelope) || !track || !measurement) return false;
    const identity = this.encodeTrack(track);
    const previous = envelope.queue?.tracks?.[envelope.queue.current];
    const saved = envelope.measurement;
    if (!identity || !previous || identity.id !== previous.id || identity.playlistEntryId !== previous.playlistEntryId ||
        !saved || saved.trackId !== identity.id || measurement.trackId !== identity.id ||
        typeof saved.playbackId !== "string" || !/^[0-9a-f]{32}$/.test(saved.playbackId) || saved.playbackId !== measurement.playbackId ||
        saved.consumption?.id !== measurement.consumption?.id || typeof PlaybackConsumption === "undefined" || !PlaybackConsumption.restore(saved.consumption)) return false;
    return this.store({ ...envelope, playing: paused ? false : envelope.playing,
      interfaceRefresh: interfaceRefresh || envelope.interfaceRefresh === true });
  }

  take(reload, sameDestinationNavigation = false) {
    this.arrivedFromInterfaceRefresh = false;
    const envelope = this.read();
    this.clear();
    if ((!reload && !sameDestinationNavigation) || !this.currentScope(envelope, reload)) return;
    try {
      const { queue, position, playing, measurement, interfaceRefresh } = envelope;
      this.arrivedFromInterfaceRefresh = sameDestinationNavigation && interfaceRefresh === true;
      if (!reload && !this.arrivedFromInterfaceRefresh) return;
      if (!Number.isFinite(position) || position < 0 || typeof playing !== "boolean" || !Array.isArray(queue?.tracks) ||
          !queue.tracks.length || queue.tracks.length > MusicReloadSession.MAX_TRACKS || !Number.isInteger(queue.current) ||
          queue.current < 0 || queue.current >= queue.tracks.length) return;
      const tracks = queue.tracks.map((track) => this.decodeTrack(track));
      if (tracks.some((track) => !track)) return;
      tracks[queue.current].resume = position;
      return { queue: { tracks, current: queue.current, unshuffled: queue.unshuffled, shuffle: queue.shuffle, repeat: queue.repeat,
        stopAfter: queue.stopAfter, playlistId: this.text(queue.playlistId) || undefined }, playing,
        measurement: measurement?.trackId === queue.tracks[queue.current].id ? measurement : undefined };
    } catch { return; }
  }

  samePage(saved, allowLegacyAlbum) {
    const current = this.pathname();
    // Only a hard reload can follow the legacy GET redirect for this
    // exact numeric album identity. Explicit refresh navigation and
    // checkpoint revision retain their existing same-path constraint.
    return saved === current || (allowLegacyAlbum && typeof saved === "string" &&
      /^\/coleccion\/[1-9][0-9]{0,18}$/.test(saved) &&
      current === saved.replace("/coleccion/", "/albums/"));
  }

  text(value) { return typeof value === "string" ? value.slice(0, 512) : ""; }
  position(value) { const n = Number(value); return Number.isFinite(n) && n >= 0 ? n : 0; }
  audioType(value) { return ["audio/aac", "audio/flac", "audio/mpeg", "audio/wav"].includes(value) ? value : undefined; }
  id(value) { return typeof value === "string" && /^[1-9][0-9]{0,15}$/.test(value) ? value : undefined; }
  cover(value, id) {
    const path = typeof value === "string" ? value.split("?")[0] : "";
    return /^\/(?:titulo|coleccion|listas-musicales|diseno-tapa)\/[1-9][0-9]{0,15}\/portada$/.test(path) ? path : `/titulo/${id}/portada`;
  }

  encodeTrack(track) {
    const id = typeof track?.streamUrl === "string" && track.streamUrl.match(/^\/titulo\/([1-9][0-9]{0,15})\/stream$/)?.[1];
    if (!id || track.progressUrl !== `/titulo/${id}/actividad` || track.playbackUrl !== `/titulo/${id}/reproduccion`) return;
    return { id, title: this.text(track.title), artist: this.text(track.artist),
      streamType: this.audioType(track.streamType), playlistEntryId: this.id(track.playlistEntryId), added: track.added === true, playlistExtra: Boolean(track.playlistExtra), resume: this.position(track.resume),
      release: { id: this.text(track.release?.id), title: this.text(track.release?.title), cover: this.cover(track.release?.cover, id) } };
  }

  decodeTrack(track) {
    const id = this.id(track?.id);
    if (!id) return;
    return { title: this.text(track.title), artist: this.text(track.artist), filename: "",
      streamType: this.audioType(track.streamType), playlistEntryId: this.id(track.playlistEntryId), added: track.added === true, playlistExtra: track.playlistExtra === true, resume: this.position(track.resume),
      release: { id: this.text(track.release?.id), title: this.text(track.release?.title), cover: this.cover(track.release?.cover, id) },
      detailsUrl: `/titulo/${id}`, streamUrl: `/titulo/${id}/stream`, playbackUrl: `/titulo/${id}/reproduccion`, progressUrl: `/titulo/${id}/actividad` };
  }
}
