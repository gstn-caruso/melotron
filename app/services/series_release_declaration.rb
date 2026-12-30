# A confirmed, explicitly delimited release in the indexed library. Existing
# files retain their identity (and therefore playback, comments and ratings).
class SeriesReleaseDeclaration
  class Invalid < ArgumentError; end

  def initialize(parent:, saga:, root_path:, item_ids:, distribution:, title:, source_url:, year: nil, synopsis: nil)
    @parent = parent
    @saga = saga
    @root_path = root_path
    @item_ids = item_ids
    @distribution = distribution
    @title = title
    @source_url = source_url
    @year = year
    @synopsis = synopsis
  end

  def call
    LibraryScanLock.synchronize do
      MediaCollection.transaction do
        @parent.lock!
        @saga.lock!
        validate_declaration!
        invalid! unless @parent.available? && @parent.kind == "series" && @saga.source_key == @parent.source_key
        invalid! unless @saga.members.where(role: "series", media_collection_id: @parent.id).where.not(decision: "excluded").exists?

        release = MediaCollection.find_by(source_key: @parent.source_key, relative_path: @root_path)
        if release && (release.kind != "series" || release.distribution != @distribution || release.distribution_source_url != @source_url)
          invalid!
        end
        entries = indexed_episodes
        if release
          # Idempotent for the declared members even if later, unreviewed files
          # appear in that directory. A repeated declaration cannot expand it.
          declared_ids = MediaItem.where(source_key: @parent.source_key, media_collection_id: release.id).ids
          invalid! unless declared_ids.sort == @item_ids.sort
          entries = entries.select { |entry| declared_ids.include?(entry.id) }
        end
        invalid! unless entries.map(&:id).sort == @item_ids.sort &&
          entries.all? { |entry| [@parent.id, release&.id].compact.include?(entry.media_collection_id) }
        invalid! unless @saga.members.where(role: "ova", media_item_id: @item_ids).where.not(decision: "excluded").pluck(:media_item_id).sort == @item_ids.sort

        release ||= create_release!
        existing_member = @saga.members.find_by(media_collection_id: release.id)
        invalid! if existing_member && (existing_member.role != "series" || existing_member.decision == "excluded")
        @saga.members.create!(media_collection: release, role: "series", evidence: "manual", decision: "included") unless existing_member
        MediaItem.where(id: @item_ids, source_key: @parent.source_key).where.not(media_collection_id: release.id).update_all(media_collection_id: release.id)
        release
      end
    end
  end

  private

  def validate_declaration!
    invalid! unless @root_path.is_a?(String) && @root_path.valid_encoding? && @root_path.bytesize <= 1024 &&
      @root_path.start_with?("#{@parent.relative_path}/") && !@root_path.match?(/[\\\p{Cc}]/) &&
      @root_path.split("/", -1).none? { |part| part.blank? || part.in?(%w[. ..]) }
    invalid! unless @item_ids.is_a?(Array) && @item_ids.size.between?(2, 500) &&
      @item_ids.all? { |id| id.is_a?(Integer) && id.positive? } && @item_ids.uniq.size == @item_ids.size
    invalid! unless MediaCollection::DISTRIBUTIONS.include?(@distribution) && MediaCollection.distribution_source?(@source_url)
    invalid! unless @title.is_a?(String) && @title.strip.present? && @title.bytesize <= 400
    invalid! unless @year.nil? || @year.is_a?(Integer) && @year.between?(1000, 9999)
    invalid! unless @synopsis.nil? || @synopsis.is_a?(String) && @synopsis.bytesize <= 20_000
  end

  def indexed_episodes
    pattern = "#{MediaItem.sanitize_sql_like(@root_path)}/%"
    MediaItem.in_source_key(@parent.source_key).where(kind: "episode").where("relative_path LIKE ? ESCAPE '\\'", pattern)
      .select { |entry| entry.relative_path.start_with?("#{@root_path}/") }
  end

  def create_release!
    overlapping = MediaCollection.where(source_key: @parent.source_key).where.not(distribution: nil).pluck(:relative_path).any? do |path|
      path.start_with?("#{@root_path}/") || @root_path.start_with?("#{path}/")
    end
    invalid! if overlapping

    label = MediaText.without_year(File.basename(@root_path)).sub(/\A(?:19|20)\d{2}\s+-\s+/, "")
    release = MediaCollection.create!(source_key: @parent.source_key, relative_path: @root_path, category: @parent.category,
      kind: "series", title: label, search_text: MediaText.normalize([label, @parent.category].join(" ")),
      scan_token: @parent.scan_token, available: true, distribution: @distribution, distribution_source_url: @source_url)
    release.store_manual_metadata!({ "title" => @title.strip, "year" => @year, "synopsis" => @synopsis }.compact)
    release
  end

  def invalid! = raise(Invalid, "The declared series release does not match the confirmed catalogue members")
end
