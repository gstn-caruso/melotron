class MediaFeedback
  RATINGS = (1..5).freeze

  def initialize(title, profile:)
    @title = title
    @profile = profile
  end

  def publish(body: nil, rating: nil, spoilers: false)
    rating = rating.presence
    return :invalid_rating unless rating.nil? || rating == "remove" || RATINGS.map(&:to_s).include?(rating)

    comment = @title.media_comments.build(profile: @profile, body: body, spoilers: spoilers) if body.present?
    return :invalid_comment if comment && !comment.valid?
    return :empty unless comment || rating

    @title.transaction do
      comment&.save!
      if rating == "remove"
        @title.remove_rating_by(@profile)
      elsif rating
        @title.rate_by(@profile, rating)
      end
    end

    :saved
  rescue ActiveRecord::RecordInvalid
    :invalid_comment
  end
end
