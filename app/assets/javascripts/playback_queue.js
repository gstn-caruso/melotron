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
