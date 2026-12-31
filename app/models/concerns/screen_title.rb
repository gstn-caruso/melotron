module ScreenTitle
  extend ActiveSupport::Concern

  included do
    title_key = table_name == "media_collections" ? :media_collection_id : :media_item_id
    has_many :media_comments, foreign_key: title_key, dependent: :delete_all
    has_many :media_ratings, foreign_key: title_key, dependent: :delete_all
    has_many :film_sources, foreign_key: title_key, dependent: :delete_all
    has_one :imdb_title_match, foreign_key: title_key, dependent: :delete
    has_many :imdb_match_decisions, foreign_key: title_key, dependent: :delete_all
  end

  def rate_by(profile, value)
    rating = MediaRating.parse(value)
    return false unless rating

    title_key = self.class.reflect_on_association(:media_ratings).foreign_key
    media_ratings.upsert({ profile_id: profile.id, rating: rating }, unique_by: [title_key, :profile_id])
    true
  end

  def remove_rating_by(profile)
    media_ratings.where(profile: profile).delete_all
  end

  def imdb_identity
    [title, original_title, year, imdb_id].to_json
  end

  def imdb_match_identity
    return imdb_identity unless kind == "episode"

    parent_identity = media_collection&.imdb_identity
    confirmed = media_collection&.manually_confirmed_imdb_id
    parent_identity = [parent_identity, confirmed] if confirmed
    [imdb_identity, media_collection_id, season, episode, parent_identity].to_json
  end

  def imdb_identity_matches?(identity)
    return identity == imdb_match_identity if kind == "episode" && media_collection&.manually_confirmed_imdb_id

    identity == imdb_identity || identity == imdb_match_identity
  end

  def local_imdb_id
    imdb_id || ImdbItems.id_from(relative_path)
  end

  def official_imdb_match
    match = imdb_title_match
    match if match && imdb_identity_matches?(match.media_identity)
  end

  def current_imdb_decisions
    imdb_match_decisions.select { |decision| decision.media_identity == imdb_match_identity }
  end

  def manually_confirmed_imdb_id
    current_imdb_decisions.find(&:confirmed?)&.imdb_id
  end

  def imdb_candidate_rejected?(id)
    current_imdb_decisions.any? { |decision| decision.imdb_id == id && !decision.confirmed? }
  end

  def catalog_imdb_id
    id = official_imdb_match&.imdb_id || manually_confirmed_imdb_id
    return id if id && !imdb_candidate_rejected?(id)
    return if kind == "episode" && media_collection&.manually_confirmed_imdb_id

    id = local_imdb_id
    id unless imdb_candidate_rejected?(id)
  end

  # A provider can identify the work in its response or by the ID used
  # for the lookup. Neither may contradict a current canonical binding.
  # Older identity-free metadata remains useful absent a manual confirmation.
  def accepts_catalog_provider_identity?(provider_id:, input_id:)
    evidence = [provider_id, input_id].filter_map { |id| ImdbItems.id_from(id) }.uniq
    return false if evidence.many? || evidence.any? { |id| imdb_candidate_rejected?(id) }

    # A rejected explicit local ID does not authorize another provider to
    # assign the work a different identity.
    expected = ImdbItems.id_from(catalog_imdb_id || local_imdb_id)
    return false if expected && evidence.any? && !evidence.include?(expected)

    manual = manually_confirmed_imdb_id
    manual.nil? || evidence.include?(manual)
  end

  def imdb_name_match_allowed?
    current_imdb_decisions.empty? && !(kind == "episode" && media_collection&.manually_confirmed_imdb_id)
  end

  def imdb_history_id
    return unless kind.in?(%w[movie series])

    id = catalog_imdb_id
    id if ImdbItems::ID.match?(id.to_s)
  end

  # Official or explicitly confirmed title identities, not filename hints.
  def verified_imdb_id
    return unless kind.in?(%w[movie series])

    id = official_imdb_match&.imdb_id || manually_confirmed_imdb_id
    id if ImdbItems::ID.match?(id.to_s) && catalog_imdb_id == id
  end

  def verified_imdb_votes
    id = verified_imdb_id
    metadata = catalog_metadata_snapshot.source("imdb")
    return unless id && metadata["input_id"] == id && metadata["match_identity"] == imdb_match_identity

    votes = metadata["num_votes"]
    votes if votes.is_a?(Integer) && votes.positive?
  end

  # A current rating for an explicitly identified title does not establish
  # a verified title match. Bind the cached score to the current identity.
  def current_imdb_rating
    metadata = catalog_metadata_snapshot.source("imdb")
    return unless metadata.key?("current_rating") && metadata["match_identity"] == imdb_match_identity

    id = catalog_imdb_id
    return unless id && metadata["input_id"] == id

    ImdbItems.community_rating(metadata["current_rating"])
  end

  def imdb_score
    match = official_imdb_match
    score = ImdbItems.community_rating(match&.rating)
    return score if score
    score = current_imdb_rating
    return score if score

    local_id = local_imdb_id
    return if local_id && imdb_candidate_rejected?(local_id)
    canonical = match&.imdb_id || manually_confirmed_imdb_id
    return if canonical && canonical != local_id && (local_id || !imdb_name_match_allowed?)
    return if !local_id && !imdb_name_match_allowed?
    return if kind == "episode" && media_collection&.manually_confirmed_imdb_id && !match

    ImdbItems.community_rating(imdb_rating)
  end

  def wikidata_film_identity
    manual_id = kind == "episode" ? media_collection&.manually_confirmed_imdb_id : manually_confirmed_imdb_id
    return imdb_identity unless manual_id

    [imdb_match_identity, manual_id].to_json
  end

  def external_film_sources
    film_sources.select do |source|
      identity = source.origin == "wikidata" ? CatalogPublicIdentity.film_source_identity(self) : imdb_identity
      source.media_identity == identity
    end.sort_by(&:origin)
      .group_by(&:provider).transform_values do |sources|
        sources.find { |source| source.rating.present? } || sources.first
      end
  end
end
