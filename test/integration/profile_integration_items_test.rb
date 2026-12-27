require "test_helper"

class ProfileIntegrationItemsTest < ActionDispatch::IntegrationTest
  test "shows only the signed-in user's integration items and replaces repeat imports" do
    owner = Profile.create!(name: "Irene", password: "test-password-123", lastfm_artists: ["Soda Stereo"])
    other_user = Profile.create!(name: "Tomás", password: "test-password-456")
    letterboxd_path = integration_profiles_path(provider: "letterboxd")
    lastfm_path = integration_profiles_path(provider: "lastfm")

    get letterboxd_path
    assert_redirected_to sign_in_path

    post sign_in_path, params: { name: owner.name, password: "test-password-123" }
    2.times do
      csv = "Date,Name,Letterboxd URI,Comment\n2026-12-08,Una película,https://boxd.it/example,Mi comentario privado\n"
      post letterboxd_csv_profiles_path, params: { csv: uploaded_csv("comments.csv", csv) }
      assert_redirected_to profiles_path
    end
    review = "Date,Name,Year,Letterboxd URI,Rating,Review\n2026-12-07,Otra película,2020,javascript:invalid,4.5,Mi reseña\n"
    post letterboxd_csv_profiles_path, params: { csv: uploaded_csv("reviews.csv", review) }
    assert_redirected_to profiles_path

    get letterboxd_path
    assert_select ".integration-item", count: 2
    assert_select ".integration-item-body", text: "Mi comentario privado"
    assert_select ".integration-item-body", text: "Mi reseña"
    assert_select ".integration-item a[href=?]", "https://boxd.it/example"
    assert_select ".integration-item a", count: 1

    get lastfm_path
    assert_select ".track-list li", text: /Soda Stereo/

    other = open_session
    other.post sign_in_path, params: { name: other_user.name, password: "test-password-456" }
    other.get letterboxd_path
    other.assert_select ".integration-item", count: 0
    other.get lastfm_path
    other.assert_select ".track-list li", count: 0

    post disconnect_profiles_path, params: { service: "letterboxd" }
    assert_empty owner.integration_items
  end

  test "imports RSS review text and keeps the diary and CSV items distinct" do
    owner = Profile.create!(name: "Amalia", password: "test-password-789")
    service = ProfileSources.new(owner)
    feed = <<~XML
      <rss xmlns:letterboxd="https://letterboxd.com"><channel>
        <item>
          <guid>letterboxd-review-12</guid>
          <link>https://letterboxd.com/amalia/film/pelicula/</link>
          <pubDate>Tue, 08 Dec 2026 12:00:00 +0000</pubDate>
          <letterboxd:filmTitle>Una película</letterboxd:filmTitle>
          <letterboxd:filmYear>2025</letterboxd:filmYear>
          <letterboxd:memberRating>4.5</letterboxd:memberRating>
          <description><![CDATA[<p><img src="poster.jpg"></p><p>Primer párrafo.</p><p>Segundo párrafo.</p>]]></description>
        </item>
        <item>
          <guid>letterboxd-watch-13</guid>
          <letterboxd:filmTitle>Otra película</letterboxd:filmTitle>
          <description><![CDATA[<p>Watched on Monday.</p>]]></description>
        </item>
      </channel></rss>
    XML
    service.define_singleton_method(:download) { |_uri| feed }
    owner.integration_items.create!(provider: "letterboxd", origin: "comments_csv", kind: "comment",
      title: "Comentario", body: "Leído desde CSV")

    2.times { service.sync_letterboxd("amalia") }
    assert_equal 2, owner.reload.letterboxd_feed.size
    assert_equal 2, owner.integration_items.count
    assert_equal "Primer párrafo.\nSegundo párrafo.", owner.integration_items.find_by!(kind: "review").body

    service.sync_letterboxd("otra_cuenta")
    assert_equal 1, owner.integration_items.count
    assert_equal "otra_cuenta", owner.letterboxd_name
  end

  test "malformed Letterboxd import leaves the previous feed and CSV records intact" do
    owner = Profile.create!(name: "Amalia", letterboxd_name: "original",
      letterboxd_feed: [{ "title" => "Anterior", "year" => 2025, "rating" => 4.0 }],
      letterboxd_import: { "ratings" => [{ "title" => "Conservada", "year" => 2024, "rating" => 3.0 }] })
    owner.integration_items.create!(provider: "letterboxd", origin: "comments_csv", kind: "comment",
      title: "Anterior", body: "Conservado")
    service = ProfileSources.new(owner)
    service.define_singleton_method(:download) { |_uri| "<rss><channel>" }

    assert_raises(ProfileSources::Error) { service.sync_letterboxd("otra_cuenta") }
    assert_raises(ProfileSources::Error) do
      service.import_letterboxd(uploaded_csv("ratings.csv", "Name,Rating\nNueva,5\n"))
    end
    assert_equal "original", owner.reload.letterboxd_name
    assert_equal "Anterior", owner.letterboxd_feed.sole.fetch("title")
    assert_equal "Conservada", owner.letterboxd_import.fetch("ratings").sole.fetch("title")
    assert_equal "Conservado", owner.integration_items.sole.body
  end

  test "shows the full imported Letterboxd list in date order on one page" do
    profile = Profile.create!(name: "Irene")
    date = Time.utc(2026, 1, 10, 12)
    items = (1..26).map do |number|
      { provider: "letterboxd", origin: "comments_csv", kind: "comment",
        title: "Comentario #{number}", body: "Comentario importado", occurred_at: date + number }
    end
    profile.integration_items.insert_all!(items)
    post sign_in_path, params: { profile_id: profile.id }

    get integration_profiles_path(provider: "letterboxd", pagina: 2)
    assert_response :success
    assert_select ".integration-item", count: 26
    assert_select ".integration-item:first-child h3", text: "Comentario 26"
    assert_select ".integration-item:last-child h3", text: "Comentario 1"
    assert_select ".pagination", count: 0
  end

  test "IMDb CSV ratings belong to the importing profile" do
    owner = Profile.create!(name: "Amalia")
    other = Profile.create!(name: "Darío")
    post sign_in_path, params: { profile_id: owner.id }

    csv = "Const,Title,Original Title,Year,Your Rating,IMDb Rating\ntt0133093,Matrix,The Matrix,1999,9,8.7\n"
    post imdb_csv_profiles_path, params: { csv: uploaded_csv("ratings.csv", csv) }
    assert_redirected_to profiles_path
    assert_equal 9, owner.reload.imdb_import.fetch("tt0133093").fetch("rating")
    assert_empty other.reload.imdb_import

    post disconnect_profiles_path, params: { service: "imdb" }
    assert_empty owner.reload.imdb_import
  end

  private

  def uploaded_csv(filename, content)
    Rack::Test::UploadedFile.new(StringIO.new(content), "text/csv", original_filename: filename)
  end
end
