require "test_helper"

class ProfileSourceReadersTest < Minitest::Test
  def test_parses_letterboxd_rss_without_a_network_client_or_profile
    feed = LetterboxdFeedReader.new.parse(<<~XML)
      <rss xmlns:letterboxd="https://letterboxd.com"><channel>
        <item><guid>letterboxd-review-12</guid><link>https://boxd.it/example</link>
          <letterboxd:filmTitle>Faro</letterboxd:filmTitle><letterboxd:filmYear>2020</letterboxd:filmYear>
          <letterboxd:memberRating>4.5</letterboxd:memberRating>
          <description><![CDATA[<p>Uno.</p><p>Dos.</p>]]></description>
        </item>
        <item><guid>watched-13</guid><letterboxd:filmTitle>Costa</letterboxd:filmTitle></item>
      </channel></rss>
    XML
    assert_equal [
      { "title" => "Faro", "year" => 2020, "rating" => 4.5 },
      { "title" => "Costa", "year" => 0, "rating" => 0.0 }
    ], feed.entries
    assert_equal "Uno.\nDos.", feed.reviews.sole.fetch(:body)
    assert_equal "review", feed.reviews.sole.fetch(:kind)
    assert_raises(ProfileSourceError) { LetterboxdFeedReader.new.parse("<rss><channel>") }
  end

  def test_csv_reviews_and_comments_have_distinct_import_results
    reader = LetterboxdCsvReader.new
    review = reader.read(upload("reviews.csv", "Date,Name,Year,Rating,Review\n2026-01-02,Faro,2020,4.5,Texto\n"))
    assert_equal "reviews", review.type
    assert_equal "reviews_csv", review.origin
    assert_equal [{ "title" => "Faro", "year" => 2020, "rating" => 4.5 }], review.entries
    assert_equal "Texto", review.records.sole.fetch(:body)
    assert_equal 1, review.count

    comments = reader.read(upload("comments.csv", "Name,Comment\nFaro,Comentario\n"))
    assert_equal "comments_csv", comments.origin
    assert_nil comments.entries
    assert_equal "comment", comments.records.sole.fetch(:kind)
    assert_equal 1, comments.count
    assert_raises(ProfileSourceError) { reader.read(upload("ratings.csv", "Name,Rating\nFaro,5\n")) }
  end

  def test_lastfm_uses_injected_transport_and_rejects_invalid_responses
    client = LastfmProfileClient.new(api_key: "fake-key", api_secret: nil,
      download: ->(_uri) { { topartists: { artist: [{ name: "Artista" }, { name: "" }] } }.to_json })
    assert_equal ["Artista"], client.top_artists("perfil")
    assert_raises(ProfileSourceError) { client.authenticate("fake-token") }

    invalid = LastfmProfileClient.new(api_key: "fake-key", api_secret: nil, download: ->(_uri) { "not JSON" })
    assert_raises(ProfileSourceError) { invalid.top_artists("perfil") }
    rejected = LastfmProfileClient.new(api_key: "fake-key", api_secret: nil,
      download: ->(_uri) { { error: 6 }.to_json })
    assert_raises(ProfileSourceError) { rejected.top_artists("perfil") }
  end

  private

  def upload(filename, contents)
    Rack::Test::UploadedFile.new(StringIO.new(contents), "text/csv", original_filename: filename)
  end
end
