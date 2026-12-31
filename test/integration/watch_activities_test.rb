require "test_helper"
require "tmpdir"

class WatchActivitiesTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @root = Dir.mktmpdir("watch-activities")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    source = MediaSource.new
    @movie = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", relative_path: "Faro.mp4",
      title: "Faro", search_text: "faro", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    @episode = MediaItem.create!(source_key: source.key, kind: "episode", category: "Series", relative_path: "Episodio.mp4",
      title: "Episodio", search_text: "episodio", byte_size: 1, file_modified_at: Time.current, scan_token: "test")
    @profile = Profile.create!(name: "Ana")
    @other = Profile.create!(name: "Luz")
    @activity = @profile.media_activities.create!(media_item: @movie, position: 24, duration: 120, played_at: Time.current, favorite: true)
    @other.media_activities.create!(media_item: @movie, position: 50, duration: 120, played_at: Time.current)
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown do
    FileUtils.rm_rf(@root)
    ENV["MELOTRON_MEDIA_SOURCE"] = @previous_source
  end

  test "continue card opens its detail and removing it preserves history, progress and other profiles" do
    get catalog_home_path
    assert_select '#continue-watching .media-card[href=?]', media_item_path(@movie)
    assert_select '#continue-watching [data-continue-dismiss]'
    assert_select '#continue-watching .card-image > .card-favorite-indicator svg[width=20][height=20]', count: 1
    assert_select '#continue-watching .card-heading > .card-favorite-indicator', count: 0
    original = @activity.attributes.slice("position", "duration", "played_at", "completed_at", "favorite", "completed")

    patch media_watch_activity_path(@movie), params: { operation: "dismiss", from: "home" }, headers: { "Accept" => Mime[:turbo_stream].to_s }
    assert_response :success
    assert_select 'turbo-stream[target=continue-watching]'
    assert_equal original, @activity.reload.attributes.slice(*original.keys)
    assert @activity.continue_dismissed?
    get catalog_home_path
    assert_select '#continue-watching .media-card', count: 0
    get media_item_path(@movie)
    assert_select 'a[href=?]', media_item_path(@movie, reproducir: 1), text: /Continuar|Continue/
    assert_select '.screen-overview #watch-status[data-watched=false] [data-watch-toggle]'
    assert_select '.movie-detail #comunidad'
    assert_select '.screen-overview .detail-actions a[href=?]', media_item_path(@movie, reproducir: 1)
    post sign_in_path, params: { profile_id: @other.id }
    get catalog_home_path
    assert_select '#continue-watching .media-card[href=?]', media_item_path(@movie)
  end

  test "manual watched state does not manufacture playback time and can be corrected" do
    patch media_watch_activity_path(@episode), params: { operation: "watched" }
    assert_redirected_to media_item_path(@episode, anchor: "watch-status")
    activity = @profile.media_activities.find_by!(media_item: @episode)
    assert activity.watched?
    assert_equal [0, 0, nil, nil], [activity.position, activity.duration, activity.played_at, activity.completed_at]
    get media_item_path(@episode)
    assert_select '#watch-status[data-watched=true] [data-watch-toggle]'
    assert_select 'form.discussion-composer[action=?]', media_discussion_comments_path(tipo: "titulo", id: @episode.id)
    post media_discussion_comments_path(tipo: "titulo", id: @episode.id), params: { feedback: { rating: "4" } }
    assert_equal 4.0, @episode.media_ratings.find_by!(profile: @profile).rating
    patch media_watch_activity_path(@episode), params: { operation: "unwatched" }
    refute activity.reload.watched?
    assert_nil activity.played_at
    assert_nil activity.completed_at
    assert_empty @other.media_activities.where(media_item: @episode)
  end

  test "unmarking a natural completion retains historical playback and only later real completion restores viewed state" do
    @activity.update!(completed: true, completed_at: 1.day.ago, position: 110)
    old_completion = @activity.completed_at
    patch media_watch_activity_path(@movie), params: { operation: "unwatched" }
    refute @activity.reload.watched?
    assert_equal old_completion, @activity.completed_at
    post media_activity_path(@movie), params: { position: 10, duration: 120, progress_revision: 1 }, as: :json
    refute @activity.reload.watched?
    assert_equal old_completion, @activity.completed_at
    post media_activity_path(@movie), params: playback_evidence(@movie, profile: @profile, id: "d" * 32, duration: 120, ranges: [[0, 90_000]]).merge(position: 90, progress_revision: 1), as: :json
    assert @activity.reload.watched?
    assert_equal old_completion, @activity.completed_at
  end

  test "the real progress endpoint requires measured coverage and rejects fake duration and seek-only end" do
    payload = playback_evidence(@movie, profile: @profile, id: "a" * 32, duration: 120, ranges: [[0, 90_000]])
    post media_activity_path(@movie), params: { position: 120, duration: 120, completed: true }, as: :json
    assert_response :no_content
    refute @activity.reload.watched?
    post media_activity_path(@movie), params: payload.merge(position: 90, playback_consumption: { id: "a" * 32, months: {} }), as: :json
    assert_response :unprocessable_content
    refute @activity.reload.watched?
    post media_activity_path(@movie), params: payload.merge(position: 89.999, playback_coverage: { id: "a" * 32, ranges: [[0, 89_999]] }), as: :json
    assert_response :no_content
    refute @activity.reload.watched?
    post media_activity_path(@movie), params: payload.merge(position: 90), as: :json
    assert_response :no_content
    assert @activity.reload.watched?
    get catalog_home_path
    assert_select "#continue-watching .media-card[href=?]", media_item_path(@movie), count: 0
    get media_item_path(@movie)
    assert_select "#watch-status[data-watched=true]"
    assert_not @other.media_activities.find_by!(media_item: @movie).watched?
  end

  test "late requests from every previous player revision cannot revive dismissed or manually watched titles" do
    patch media_watch_activity_path(@movie), params: { operation: "dismiss" }
    assert_equal 1, @activity.reload.progress_revision
    post media_activity_path(@movie), params: { position: 60, duration: 120, progress_session: "a" * 32, progress_sequence: 100, progress_revision: 0 }, as: :json
    assert_response :no_content
    assert_equal 24, @activity.reload.position
    assert @activity.continue_dismissed?
    post media_activity_path(@movie), params: { position: 120, duration: 120, completed: true, progress_session: "b" * 32, progress_sequence: 101 }, as: :json
    assert_nil @activity.reload.completed_at

    get media_item_path(@movie, reproducir: 1)
    assert_select 'video[data-progress-revision="1"][data-resume="24.0"]'
    post media_activity_path(@movie), params: { position: 25, duration: 120, progress_session: "c" * 32, progress_sequence: 102, progress_revision: 1 }, as: :json
    refute @activity.reload.continue_dismissed?
    get catalog_home_path
    assert_select '#continue-watching .media-card[href=?]', media_item_path(@movie)

    patch media_watch_activity_path(@movie), params: { operation: "watched" }
    original = @activity.reload.attributes.slice("position", "duration", "played_at", "completed_at")
    assert @activity.watched?
    assert_equal 2, @activity.progress_revision
    post media_activity_path(@movie), params: { position: 90, duration: 120, progress_revision: 1 }, as: :json
    assert_equal original, @activity.reload.attributes.slice(*original.keys)
    get catalog_home_path
    assert_select '#continue-watching .media-card', count: 0
    patch media_watch_activity_path(@movie), params: { operation: "unwatched" }
    refute @activity.reload.watched?
    get catalog_home_path
    assert_select '#continue-watching .media-card[href=?]', media_item_path(@movie)
  end
end
