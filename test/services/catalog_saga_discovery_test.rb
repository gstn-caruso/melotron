require "test_helper"
require "tmpdir"

class CatalogSagaDiscoveryTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @old_source = ENV["MELOTRON_MEDIA_SOURCE"]
    @old_model = ENV["MELOTRON_SAGA_CODEX_SOCKET"]
    @root = Dir.mktmpdir("catalog-saga")
    ENV["MELOTRON_MEDIA_SOURCE"] = @root
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = "/tmp/saga-fake-test.sock"
    @source = MediaSource.new
    %w[
      Anime/Crimson/Season_1/S01E01.mp4
      Anime/Crimson/Season_2/S02E01.mp4
      Anime/Crimson/Películas/Film.mp4
      Anime/Crimson/OVA/OVA1.mp4
      Anime/Crimson/Extras/Entrevista.mp4
      Anime/Crimson_Otra/S01E01.mp4
    ].each { |relative| add_file(relative.tr("_", " ")) }
    clear_enqueued_jobs
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"] = @old_source
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = @old_model
    FileUtils.rm_rf(@root)
  end

  test "new files in a common explicit franchise root persist one saga and only its changed input queues" do
    assert_enqueued_jobs 1, only: GenerateCatalogSagaJob do
      LibraryScan.new(@source).call
    end
    saga = CatalogSaga.where(source_key: @source.key).sole
    assert_equal "Anime/Crimson", saga.root_path
    assert_equal "Crimson", saga.title
    assert_equal %w[episode episode extra movie ova series], saga.members.pluck(:role).sort
    first_refs = saga.members.map(&:reference).sort
    original_signature = saga.input_signature
    original_token = saga.request_token

    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
    add_file("Anime/Crimson Otra/S01E02.mp4")
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
    assert_equal original_signature, saga.reload.input_signature
    assert_equal original_token, saga.request_token

    movie = saga.members.find_by(role: "movie").media_item
    old_path = movie.relative_path
    renamed_path = "Anime/Crimson/Películas/Film corregido.mp4"
    FileUtils.mv(File.join(@root, old_path), File.join(@root, renamed_path))
    movie.update!(relative_path: renamed_path)
    add_file("Recitales/Banda/Concierto.mp4")
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
    assert_equal movie.id, MediaItem.find_by!(source_key: @source.key, relative_path: renamed_path).id
    assert_equal original_token, saga.reload.request_token
    assert_equal original_signature, CatalogSagaEditorialInput.new(saga).signature

    add_file("Anime/Crimson/Season 2/S02E02.mp4")
    assert_enqueued_jobs 1, only: GenerateCatalogSagaJob do
      LibraryScan.new(@source).call
    end
    assert_equal saga.id, CatalogSaga.where(source_key: @source.key).sole.id
    assert_equal 7, saga.reload.members.count
    assert_empty first_refs - saga.members.map(&:reference)
    refute_equal original_signature, saga.input_signature
    refute_equal original_token, saga.request_token
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
  end

  test "generic movie folders need confirmation, while explicitly named franchise folders are discovered" do
    ENV["MELOTRON_SAGA_CODEX_SOCKET"] = ""
    add_file("Películas/Comedia/Uno.mp4")
    add_file("Películas/Comedia/Dos.mp4")
    add_file("Anime/Películas/Mercurio/Uno.mp4")
    add_file("Anime/Películas/Mercurio/Dos.mp4")
    File.write(File.join(@root, "Anime/Películas/Mercurio/Uno.nfo"), "<movie><title>Mercurio I</title></movie>")
    File.write(File.join(@root, "Anime/Películas/Mercurio/Dos.nfo"), "<movie><title>Mercurio II</title></movie>")
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) { LibraryScan.new(@source).call }
    assert_equal ["Anime/Crimson", "Anime/Películas/Mercurio"], CatalogSaga.in_source_key(@source.key).order(:root_path).pluck(:root_path)
    manual = CatalogSagaDiscovery.new(@source.key).confirm_folder("Películas/Comedia")
    assert_equal 2, manual.members.count
    assert_equal "disabled", manual.generation_state
    assert manual.qualified?
    assert_equal ["included"], manual.members.distinct.pluck(:decision)
    assert_raises(ArgumentError) { CatalogSagaDiscovery.new(@source.key).confirm_folder("Anime/Películas") }
  end

  test "same-folder fallback labels need independent identity or explicit confirmation" do
    add_file("Anime/Películas/Alias/Uno.mp4")
    add_file("Anime/Películas/Alias/Dos.mp4")
    LibraryScan.new(@source).call
    assert_nil CatalogSaga.in_source_key(@source.key).find_by(root_path: "Anime/Películas/Alias")
    aliases = MediaItem.in_source(@source).where("relative_path LIKE ?", "Anime/Películas/Alias/%")
    assert_equal ["Alias"], aliases.distinct.pluck(:title)

    confirmed = CatalogSagaDiscovery.new(@source.key).confirm_folder("Anime/Películas/Alias")
    assert confirmed.qualified?
    assert_equal ["included"], confirmed.members.distinct.pluck(:decision)
    aliases.each do |entry|
      entry.create_imdb_title_match!(imdb_id: "tt1000001", media_identity: entry.imdb_identity, rating: 7)
    end
    refute confirmed.reload.qualified?
    assert_raises(ArgumentError) { CatalogSagaDiscovery.new(@source.key).confirm_folder("Anime/Películas/Alias") }
    assert_equal 2, confirmed.members.count
  end

  test "outer index rollback leaves neither persisted saga nor queued agent" do
    assert_no_enqueued_jobs(only: GenerateCatalogSagaJob) do
      ActiveRecord::Base.transaction do
        LibraryScan.new(@source).call
        assert_equal 1, CatalogSaga.in_source_key(@source.key).count
        raise ActiveRecord::Rollback
      end
    end
    assert_empty CatalogSaga.in_source_key(@source.key)
    assert_empty MediaItem.in_source(@source)
  end

  private

  def add_file(relative)
    path = Pathname(@root).join(relative)
    path.dirname.mkpath
    path.write("synthetic")
  end
end
