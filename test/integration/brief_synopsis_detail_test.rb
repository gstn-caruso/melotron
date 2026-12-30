require "test_helper"

class BriefSynopsisDetailTest < ActionDispatch::IntegrationTest
  setup do
    @previous = ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"]
    ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = "1"
    @source = MediaSource.new
    @profile = Profile.create!(name: "Synthetic brief")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  teardown { ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = @previous }

  test "actual detail shows only current stored brief and no expansion; reads make no changes" do
    text = "Una protagonista descubre una señal. Su equipo investiga los indicios. Una decisión los enfrenta. " +
      ("Esto es una frase sintética añadida para la prueba. " * 20)
    film = MediaItem.create!(source_key: @source.key, kind: "movie", category: "Películas", title: "Synthetic brief",
      relative_path: "Fixture/Synopsis.mp4", search_text: "brief", scan_token: "test", byte_size: 1, file_modified_at: Time.current,
      description: text)
    assert_equal({ pending: 1, prepared: 0 }, BriefSynopsisBackfill.new(@source).call)
    assert_empty film.reload.brief_synopses
    assert_equal({ pending: 1, prepared: 1 }, BriefSynopsisBackfill.new(@source).call(apply: true, limit: 1))
    saved = film.reload.brief_synopses
    assert_no_changes -> { film.reload.brief_synopses } do
      get media_item_path(film)
      assert_response :success
      assert_select ".movie-overview .detail-description", text: "Una protagonista descubre una señal. Su equipo investiga los indicios. Una decisión los enfrenta."
      assert_select ".film-synopsis details", count: 0
      assert_select ".synopsis-more,.synopsis-less", count: 0
    end
    assert_equal text, film.reload.description
    assert_equal saved, film.brief_synopses
    assert_equal({ pending: 0, prepared: 0 }, BriefSynopsisBackfill.new(@source).call)
  end
end
