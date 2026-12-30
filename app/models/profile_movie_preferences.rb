# Personal catalog preferences are not watch history or editorial input.
# Reuse the existing unique profile/item row without touching playback/rating.
class ProfileMoviePreferences
  OPERATIONS = %w[like dislike hide restore].freeze

  def initialize(profile)
    @profile = profile
  end

  def update!(movie, operation)
    raise ArgumentError, "Invalid video preference" unless movie.video_preferences_supported? && OPERATIONS.include?(operation)

    @profile.with_lock do
      activity = @profile.media_activities.create_or_find_by!(media_item: movie)
      activity.with_lock do
        case operation
        when "like", "dislike"
          reaction = operation == "like" ? "liked" : "disliked"
          activity.movie_reaction = activity.movie_reaction == reaction ? nil : reaction
        when "hide", "restore"
          activity.movie_hidden = operation == "hide"
        end

        hidden_changed = activity.movie_hidden_changed?
        activity.save! if activity.changed?
        if hidden_changed
          # Favorites membership is unchanged, but the playable visible queue
          # must not reuse a pre-hide cached list.
          @profile.increment!(:favorites_revision)
          ActiveRecord.after_all_transactions_commit { FavoriteCatalog.evict(@profile.id) }
        end
      end
      activity
    end
  end

  def hidden_ids
    @hidden_ids ||= @profile.media_activities.where(movie_hidden: true).joins(:media_item).where(media_items: { kind: MediaItem::VIDEO_KINDS }).pluck(:media_item_id).to_set
  end

  def visible_items(scope)
    scope.where.not(id: hidden_ids.to_a)
  end

  def visible_members(members)
    members.reject { |member| hidden_ids.include?(member.media_item_id) }
  end
end
