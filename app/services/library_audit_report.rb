class LibraryAuditReport
  PAGE_SIZE = 25
  attr_reader :refresh, :run, :missing_count, :incidence_count, :candidate_count, :identity_count, :exact_count, :page

  def initialize(source, page:, size: nil)
    @entries = MediaItem.where(source_key: source.key)
    @refresh = LibraryRefreshRun.latest(source)
    @run = LibraryAuditRun.latest(source)
    @page = [Integer(page, exception: false).to_i, 1].max
    @page = [@page, 100_000].min
    @observations = LibraryAuditObservation.current_revision.merge(@entries)
    @missing_count = @entries.where(available: false).count
    @incidence_count = incidences_scope.count
    @candidate_sizes = @entries.where(available: true).where("byte_size > 0").group(:byte_size).having("COUNT(*) > 1").count
    @candidate_count = @candidate_sizes.length
    @selected_size = Integer(size, exception: false)
    @selected_size = nil unless @candidate_sizes.key?(@selected_size)
    @identity_groups = @entries.where(available: true, kind: "movie").includes(:imdb_title_match)
      .group_by(&:imdb_history_id).reject { |id, entries| id.nil? || entries.length < 2 }
    @identity_count = @identity_groups.length
    @exact_groups = @observations.where(media_items: { available: true })
      .where.not(sha256: nil).group("library_audit_observations.byte_size", :sha256).having("COUNT(*) > 1").count
    @exact_count = @exact_groups.length
  end

  def total_count
    @entries.count
  end

  def checked_count
    @observations.where.not(checked_at: nil).count
  end

  def missing
    paginate(@entries.where(available: false).order(:id)).includes(:library_audit_observation)
  end

  def incidences
    paginate(incidences_scope.order(id: :desc)).includes(:media_item)
  end

  def candidates
    sizes = @selected_size ? [@selected_size] : @candidate_sizes.keys.sort.slice(offset, PAGE_SIZE).to_a
    sizes.map do |size|
      [size, @candidate_sizes.fetch(size), @entries.where(available: true, byte_size: size)
        .includes(:library_audit_observation).order(:id).offset(@selected_size ? offset : 0).limit(PAGE_SIZE)]
    end
  end

  def identity_candidates
    @identity_groups.keys.sort.slice(offset, PAGE_SIZE).to_a.map { |id| [id, @identity_groups.fetch(id)] }
  end

  attr_reader :selected_size

  def exact
    @exact_groups.keys.sort.slice(offset, PAGE_SIZE).to_a.map do |size, digest|
      [@exact_groups.fetch([size, digest]), @observations.where(byte_size: size, sha256: digest, media_items: { available: true })
        .includes(:media_item).limit(PAGE_SIZE)]
    end
  end

  def next_page?
    count = @selected_size ? @candidate_sizes.fetch(@selected_size) : [missing_count, incidence_count, candidate_count, identity_count, exact_count].max
    count > offset + PAGE_SIZE
  end

  private

  def incidences_scope
    @observations.where("library_audit_observations.status != ? OR library_audit_observations.playback_failed_at IS NOT NULL", "ok")
  end

  def offset
    (page - 1) * PAGE_SIZE
  end

  def paginate(scope)
    scope.offset(offset).limit(PAGE_SIZE)
  end
end
