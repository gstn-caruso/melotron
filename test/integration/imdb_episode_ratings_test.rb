require "test_helper"
require "tmpdir"
require "zlib"

class ImdbEpisodeRatingsTest < ActionDispatch::IntegrationTest
  setup do
    @source = MediaSource.new
    @series = MediaCollection.create!(source_key: @source.key, kind: "series", title: "Órbita",
      category: "Series", relative_path: "Series/Órbita", search_text: "orbita", scan_token: "test")
    @series.create_imdb_title_match!(imdb_id: "tt2000000", media_identity: @series.imdb_identity, rating: 8.5)
    @profile = Profile.create!(name: "Ana")
    post sign_in_path, params: { profile_id: @profile.id }
  end

  test "the series detail compares confirmed episode ratings by season and retains playback and episode list" do
    second = episode("Segundo", season: 1, number: 2)
    first = episode("Primero", season: 1, number: 1)
    missing = episode("Pendiente", season: 1, number: 3)
    special = episode("Especial", season: 0, number: 0)
    next_season = episode("Otra temporada", season: 2, number: 1)
    confirm(first, "tt2000001", 9.4)
    confirm(second, "tt2000002", 7.0)
    confirm(special, "tt2000004", 3.9)
    confirm(next_season, "tt2000005", 5.4)

    get media_collection_path(@series), headers: { "Accept-Language" => "es" }

    assert_response :success
    assert_select "section.imdb-episode-ratings h2", text: "Puntajes IMDb por episodio"
    assert_equal ["Temporada 0", "Temporada 1", "Temporada 2"], css_select(".imdb-episode-season h3").map(&:text)
    assert_select ".imdb-episode-season:nth-of-type(2)" do |groups|
      assert_select ".imdb-episode-average", text: "Promedio: 8,2/10"
      assert_select ".imdb-episode-coverage", text: "2 de 3 episodios con datos"
      assert_equal [first, second, missing].map { |item| media_item_path(item) }, groups.first.css(".imdb-episode-cell").map { |cell| cell["href"] }
      assert_select "a.imdb-episode-score--excellent[href=?] .imdb-episode-rating", media_item_path(first), text: "9,4/10"
      assert_select "a.imdb-episode-score--good[href=?] .imdb-episode-rating", media_item_path(second), text: "7,0/10"
      assert_select "a.imdb-episode-score--missing[href=?] .imdb-episode-rating", media_item_path(missing), text: "Sin datos"
      assert_select "a[href=?][aria-label*=?]", media_item_path(first), "Primero"
    end
    assert_select ".imdb-episode-season:nth-of-type(3)" do
      assert_select ".imdb-episode-average", count: 0
      assert_select ".imdb-episode-coverage", text: "1 de 1 episodio con datos"
    end
    assert_select ".track-section a[href=?]", media_item_path(missing)
    assert_select ".detail-actions a[href=?]", media_item_path(first, reproducir: 1, desde_serie: 1, temporada: "1")
    assert_select ".imdb-episode-ratings .imdb-credit", text: /Information courtesy of IMDb/
  end

  test "missing, stale and conflicting bindings do not invent a rating or inflate a season average" do
    first = episode("Primero", season: 1, number: 1)
    duplicate = episode("Otro archivo", season: 1, number: 1)
    second = episode("Segundo", season: 1, number: 2)
    nfo = episode("NFO", season: 1, number: 3, imdb_rating: 8.9)
    stale = episode("Viejo", season: 1, number: 4)
    unrelated = episode("Otra serie", season: 1, number: 5)
    conflicting = episode("Conflicto", season: 1, number: 5)
    wrong_parent = episode("Otra identidad", season: 1, number: 6)
    unnumbered = episode("Sin numeración", season: nil, number: nil)
    confirmed = episode("Numeración IMDb", season: nil, number: nil)
    episode("Fuera de la biblioteca", season: 1, number: 10, available: false)
    episode("Otra fuente", season: 1, number: 11, source_key: "other")

    confirm(first, "tt2000001", 9.0)
    confirm(duplicate, "tt2000001", 9.0)
    confirm(second, "tt2000002", 5.0)
    confirm(stale, "tt2000003", 10.0)
    stale.update!(title: "Identidad cambiada")
    confirm(unrelated, "tt2000004", 9.9)
    confirm(conflicting, "tt2000005", 8.0)
    confirm(wrong_parent, "tt2000008", 9.8, parent: "tt9999999")
    confirm(unnumbered, "tt2000006", 8.0)
    confirm(confirmed, "tt2000007", 7.1, season: 2, number: 3)

    get media_collection_path(@series), headers: { "Accept-Language" => "en" }
    assert_response :success
    assert_select ".imdb-episode-season:nth-of-type(1)" do
      assert_select ".imdb-episode-cell", count: 6
      assert_select ".imdb-episode-coverage", text: "2 of 6 episodes with data"
      assert_select ".imdb-episode-average", text: "Average: 7.0/10"
      assert_select ".imdb-episode-score--missing[href=?]", media_item_path(nfo)
      assert_select ".imdb-episode-score--missing[href=?]", media_item_path(stale)
      assert_select ".imdb-episode-score--missing[href=?]", media_item_path(wrong_parent)
      assert_select ".imdb-episode-score--missing", count: 4
    end
    assert_select ".imdb-episode-season:nth-of-type(2)" do
      assert_select "h3", text: "Season 2"
      assert_select ".imdb-episode-cell[href=?] .imdb-episode-rating", media_item_path(confirmed), text: "7.1/10"
    end
    assert_select ".imdb-episode-season:nth-of-type(3)" do
      assert_select "h3", text: "Unconfirmed season"
      assert_select ".imdb-episode-cell[href=?] .imdb-episode-rating", media_item_path(unnumbered), text: "No data"
    end
    assert_select ".track-section a[href=?]", media_item_path(duplicate)
    assert_select ".track-section a[href=?]", media_item_path(conflicting)
  end


  test "a repeated IMDb ID at different positions invalidates both and an unverified parent cannot contribute" do
    first = episode("Primero", season: 1, number: 1)
    second = episode("Segundo", season: 2, number: 2)
    third = episode("Tercero", season: 2, number: 3)
    confirm(first, "tt2000001", 9.8)
    confirm(second, "tt2000001", 9.8)
    confirm(third, "tt2000003", 7.5)

    get media_collection_path(@series)
    [first, second].each do |entry|
      assert_select ".imdb-episode-score--missing[href=?]", media_item_path(entry)
    end
    assert_select ".imdb-episode-cell[href=?] .imdb-episode-rating", media_item_path(third), text: "7,5/10"
    assert_select ".imdb-episode-average", count: 0

    @series.imdb_title_match.destroy!
    get media_collection_path(@series)
    assert_select ".imdb-episode-cell.imdb-episode-score--missing", count: 3
    assert_select ".imdb-episode-average", count: 0
  end


  test "correcting the series identity removes old episode ratings until the verified new episodes are imported" do
    first = episode("Primero", season: 1, number: 1, imdb_rating: 9.9)
    second = episode("Segundo", season: 1, number: 2, imdb_rating: 9.8)
    confirm(first, "tt2000001", 9.4)
    confirm(second, "tt2000002", 9.0)
    get media_collection_path(@series), headers: { "Accept-Language" => "es" }
    assert_select ".imdb-episode-average", text: "Promedio: 9,2/10"

    Dir.mktmpdir do |directory|
      rows = [
        ["tt3000000", "tvSeries", "Órbita", "Órbita", "0", "2022", "\\N", "45", "Drama"],
        ["tt3000001", "tvEpisode", "Primero", "Primero", "0", "2022", "\\N", "45", "Drama"],
        ["tt3000002", "tvEpisode", "Segundo", "Segundo", "0", "2022", "\\N", "45", "Drama"]
      ]
      Zlib::GzipWriter.open(File.join(directory, ImdbCatalog::BASICS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::BASICS).join("\t"))
        rows.each { |row| file.puts(row.join("\t")) }
      end
      Zlib::GzipWriter.open(File.join(directory, ImdbCatalog::RATINGS)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::RATINGS).join("\t"))
        file.puts("tt3000001\t6.0\t100", "tt3000002\t7.0\t100")
      end
      Zlib::GzipWriter.open(File.join(directory, ImdbCatalog::EPISODES)) do |file|
        file.puts(ImdbCatalog::HEADERS.fetch(ImdbCatalog::EPISODES).join("\t"))
        file.puts("tt3000001\ttt3000000\t1\t1", "tt3000002\ttt3000000\t1\t2")
      end
      ImdbMatchReview.new(@source).decide(directory: directory, kind: "series", local_id: @series.id, imdb_id: "tt3000000", action: "confirm")

      get media_collection_path(@series), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".imdb-episode-score--missing[href=?] .imdb-episode-rating", media_item_path(first), text: "Sin datos"
      assert_select ".track-section a[href=?]", media_item_path(second)
      assert_select ".imdb-episode-average", count: 0
      assert_nil first.reload.imdb_score
      ImdbCatalog.new(@source).refresh(directory: directory)
      get media_collection_path(@series), headers: { "Accept-Language" => "es" }
      assert_select ".imdb-episode-rating", text: "6,0/10"
      assert_select ".imdb-episode-rating", text: "7,0/10"
      assert_select ".imdb-episode-average", text: "Promedio: 6,5/10"
    end
  end

  private

  def episode(title, season:, number:, **attributes)
    MediaItem.create!({ source_key: @source.key, relative_path: "Series/Órbita/#{title}.mp4", kind: "episode",
      category: "Series", title: title, search_text: MediaText.normalize(title), scan_token: "test", byte_size: 1,
      file_modified_at: Time.current, media_collection: @series, season: season, episode: number }.merge(attributes))
  end

  def confirm(item, imdb_id, rating, season: item.season, number: item.episode, parent: "tt2000000")
    item.create_imdb_title_match!(imdb_id: imdb_id, media_identity: item.imdb_match_identity, rating: rating)
    item.record_catalog_metadata("imdb", { "match_identity" => item.imdb_match_identity, "parent_imdb_id" => parent,
      "season_number" => season, "episode_number" => number, "url" => "https://www.imdb.com/title/#{imdb_id}/" }, input_id: imdb_id)
  end
end
