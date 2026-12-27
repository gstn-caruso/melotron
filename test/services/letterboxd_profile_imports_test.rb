require "test_helper"

class LetterboxdProfileImportsTest < ActiveSupport::TestCase
  test "failed replacement rolls back account change and all previous items" do
    profile = Profile.create!(name: "Perfil", letterboxd_name: "previous",
      letterboxd_feed: [{ "title" => "Anterior" }], letterboxd_import: { "ratings" => [{ "title" => "Guardada" }] })
    profile.integration_items.create!(provider: "letterboxd", origin: "comments_csv", kind: "comment",
      title: "Anterior", body: "Texto guardado")
    corrupted_feed = LetterboxdFeedReader::Feed.new(entries: [{ "title" => "Nueva" }],
      reviews: [{ kind: "review", title: "Nueva", body: nil }])

    assert_raises(ActiveRecord::NotNullViolation) do
      LetterboxdProfileImports.new(profile).replace_feed("replacement", corrupted_feed)
    end

    assert_equal "previous", profile.reload.letterboxd_name
    assert_equal "Anterior", profile.letterboxd_feed.sole.fetch("title")
    assert_equal "Guardada", profile.letterboxd_import.fetch("ratings").sole.fetch("title")
    assert_equal "Texto guardado", profile.integration_items.sole.body
  end

  test "failed CSV replacement rolls back metadata and the rows it replaces" do
    profile = Profile.create!(name: "Perfil", letterboxd_import: { "reviews" => [{ "title" => "Anterior" }] })
    profile.integration_items.create!(provider: "letterboxd", origin: "reviews_csv", kind: "review",
      title: "Anterior", body: "Texto guardado")
    corrupted_import = LetterboxdCsvReader::Import.new(type: "reviews", entries: [{ "title" => "Nueva" }],
      origin: "reviews_csv", records: [{ kind: "review", title: "Nueva", body: nil }])

    assert_raises(ActiveRecord::NotNullViolation) do
      LetterboxdProfileImports.new(profile).replace_import(corrupted_import)
    end

    assert_equal "Anterior", profile.reload.letterboxd_import.fetch("reviews").sole.fetch("title")
    assert_equal "Texto guardado", profile.integration_items.sole.body
  end
end
