require "test_helper"
require "tmpdir"

class CatalogMetadataTest < ActionDispatch::IntegrationTest
  test "shows imported film credits and suggests only related available local films" do
    with_source do |root, source|
      %w[Faro Costa Puerto].each { |name| root.join("#{name} (2020).mp4").write("video") }
      root.join("Faro (2020).nfo").write(<<~XML)
        <movie><genre>Drama</genre><uniqueid type="imdb">tt0133093</uniqueid></movie>
      XML
      LibraryScan.new(source).call
      films = MediaItem.in_source(source).index_by(&:title)
      registry = Object.new
      registry.define_singleton_method(:wikidata) do |batch|
        batch.to_h do |film|
          details = case film.title
          when "Faro"
            { "url" => "https://www.wikidata.org/wiki/Q83495", "tags" => ["Navegación"], "credits" => {
              "director" => [{ "name" => "Ana López" }], "cast" => [{ "name" => "Sol Rey", "role" => "Capitana" }] } }
          else
            { "genres" => ["Drama"], "tags" => ["Navegación"] }
          end
          [film.id, details]
        end
      end
      registry.define_singleton_method(:cinemeta) { |_| {} }
      assert_equal 3, CatalogMetadataImport.new(source, movies: registry).refresh("films").fetch(:updated)
      assert_equal 0, CatalogMetadataImport.new(source, movies: registry).refresh("films").fetch(:updated)
      films.fetch("Puerto").update!(available: false)
      outside = films.fetch("Costa").dup
      outside.assign_attributes(source_key: "other-library", title: "Mar")
      outside.catalog_metadata["identity"] = outside.catalog_identity
      outside.save!

      get media_item_path(films.fetch("Faro")), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".catalog-credits dd", text: "Ana López"
      assert_select ".catalog-credits dd", text: "Sol Rey (Capitana)"
      assert_select "#related-media-title", text: "Películas relacionadas"
      assert_select '[aria-labelledby="related-media-title"] .media-card', count: 1
      assert_select '[aria-labelledby="related-media-title"] .media-card[href=?]', media_item_path(films.fetch("Costa"))

      root.join("Faro (2020).nfo").write("<movie><title>Otro título</title></movie>")
      LibraryScan.new(source).call
      get media_item_path(films.fetch("Faro")), headers: { "Accept-Language" => "es" }
      assert_select ".catalog-credits dd", text: "Ana López", count: 0
    end
  end

  test "shows MusicBrainz credits and album recommendations below the player" do
    with_source do |root, source|
      %w[Bruma Oleaje].each do |title|
        folder = root.join("Música", "Artista", title)
        folder.mkpath
        folder.join("01 Tema.flac").write("audio")
      end
      LibraryScan.new(source).call
      tracks = MediaItem.in_source(source).in_playback_order.to_a
      tracks.each do |track|
        MediaFileMetadata.create!(media_item: track, byte_size: track.byte_size, file_modified_at: track.file_modified_at,
          data: { "format" => { "tags" => { "GENRE" => "rock", "CONDUCTOR" => "Sol Rey" }, "duration" => "120" } })
      end
      provider = Object.new
      provider.define_singleton_method(:album_groups) { |_, _| {} }
      provider.define_singleton_method(:details) do |_, _, group:|
        { "url" => "https://musicbrainz.org/", "tags" => ["art rock"], "credits" => {
          "performer" => [{ "name" => "Ana López", "role" => "guitarra" }] } }
      end
      assert_equal 2, CatalogMetadataImport.new(source, music: provider).refresh("music").fetch(:updated)
      first, second = tracks
      get media_item_path(first, reproducir: 1), headers: { "Accept-Language" => "es" }
      assert_response :success
      assert_select ".catalog-credits dd", text: "Ana López (guitarra)"
      assert_select ".catalog-credits dd", text: "Sol Rey"
      assert_select "#related-media-title", text: "Música relacionada"
      assert_select '[aria-labelledby="related-media-title"] .media-card[href=?]', media_collection_path(second.media_collection)
      assert_select '[aria-labelledby="related-media-title"] .media-card', count: 1

      get media_collection_path(first.media_collection), headers: { "Accept-Language" => "en" }
      assert_response :success
      assert_select "#related-media-title", text: "Related music"
    end
  end

  private

  def with_source
    previous_source = ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |directory|
      ENV["MELOTRON_MEDIA_SOURCE"] = directory
      profile = Profile.create!(name: "Julia")
      post sign_in_path, params: { profile_id: profile.id }
      yield Pathname(directory), MediaSource.new
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"] = previous_source
  end
end
