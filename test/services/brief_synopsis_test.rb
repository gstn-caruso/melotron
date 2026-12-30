require "test_helper"

class BriefSynopsisTest < ActiveSupport::TestCase
  test "job persists bounded source sentences, preserves manual and original and invalidates stale publication" do
    source = MediaSource.new
    original = "Una astrónoma recibe una señal. Decide investigar con su equipo. Un dilema cambia su trabajo. " + ("La investigación continúa con distintas dificultades. " * 20)
    entry = MediaItem.create!(source_key: source.key, kind: "movie", category: "Películas", title: "Fixture",
      relative_path: "Fixture.mp4", search_text: "fixture", scan_token: "test", byte_size: 1, file_modified_at: Time.current,
      description: original)
    previous = ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"]
    ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = "1"
    ref = CatalogWorkDesignInput.reference(entry)
    PrepareBriefSynopsisJob.perform_now(source.key, ref)
    assert_equal original, entry.reload.description
    expected = "Una astrónoma recibe una señal. Decide investigar con su equipo. Un dilema cambia su trabajo."
    assert_equal expected, BriefSynopsis.new(entry).published_description(entry.display_synopsis)["text"]
    assert_equal expected, entry.brief_synopses.fetch("es").fetch("text")
    saved = entry.brief_synopses
    PrepareBriefSynopsisJob.perform_now(source.key, ref)
    assert_equal saved, entry.reload.brief_synopses
    manual = "Una descripción manual nueva. " * 30
    entry.update!(manual_metadata: { "synopsis" => manual })
    assert_nil BriefSynopsis.new(entry).published_description(entry.display_synopsis)
    PrepareBriefSynopsisJob.perform_now(source.key, ref)
    assert_equal manual, entry.reload.manual_metadata.fetch("synopsis")
    assert_equal original, entry.description
    assert_equal "Una descripción manual nueva. Una descripción manual nueva. Una descripción manual nueva.", entry.brief_synopses.fetch("es").fetch("text")
  ensure
    ENV["MELOTRON_BRIEF_SYNOPSIS_ENABLED"] = previous
  end

  test "no invented sentence or truncating a long first one" do
    assert_nil BriefSynopsis.extract("a" * 401)
    assert_equal "Una fuente breve", BriefSynopsis.extract("Una fuente breve")
  end
end
