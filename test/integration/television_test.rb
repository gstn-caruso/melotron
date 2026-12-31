require "test_helper"

class TelevisionTest < ActionDispatch::IntegrationTest
  setup { TelevisionChannel.install_defaults! }

  test "TV is a signed-in top-level section with a local world map and accessible country selection" do
    get "/tv"
    assert_redirected_to sign_in_path
    profile = Profile.create!(name: "TV fixture")
    post sign_in_path, params: { profile_id: profile.id }
    get "/tv", headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "#nav-live-tv[href='/tv'][aria-current=page]", text: "TV"
    assert_select "select[name=pais] option[value=AR][selected]", text: "Argentina"
    assert_select "select[name=pais][data-remote-picker]:not([data-catalog-filter])"
    assert_select "form.tv-country-picker button[type=submit]", text: "Ver señales"
    assert_select "select[name=pais] option[value=CV]", text: "Cabo Verde"
    assert_select "svg.tv-world-map a[href='/tv?pais=ES'] path"
    assert_select ".tv-external-list a[href='https://www.canal7.com.ar/vivo']", text: /sitio oficial/i
    assert_select "iframe, video[src], source[src]", count: 0
    assert_select "#nav-live-tv[data-turbo=false]"
    assert_select "body[data-turbo=false]"
    assert_select "button[data-tv-embed=hw4uHyct4vg]", text: "Ver señal"
    assert_select ".tv-external-list li", text: /No disponible para reproducir aquí/, count: 2
    assert_select ".tv-primary-list li", count: 3
    assert_select "details.tv-external:not([open])"
    assert_select "svg a.can-play[href='/tv?pais=AR']"
    assert_select "svg a.can-play[href='/tv?pais=ES']"
    assert_includes response.headers["Content-Security-Policy"], "frame-src https://www.youtube.com/embed/"
    get "/tv", params: { pais: "ES" }
    assert_response :success
    assert_select "#tv-country-title", text: "España"
    assert_select ".tv-external-list a[href='https://www.rtve.es/play/videos/directo/la-1/']"
    assert_select ".tv-external-list a[href='https://www.canal7.com.ar/vivo']", count: 0
    assert_select "button[data-tv-embed=b4tE5aKhtlg]"
    assert_select "iframe", count: 0
    assert_includes response.headers["Content-Security-Policy"], "frame-src https://www.youtube.com/embed/"
    get "/tv", params: { pais: "QA" }
    assert_select "button[data-tv-embed=gCNeDWCI0vo]"
    assert_select "iframe", count: 0
    get "/tv", params: { pais: "BR" }
    assert_response :success
    assert_select ".tv-primary-list button[data-tv-provider=camara][data-tv-embed=camara]", text: "Ver señal"
    assert_select ".tv-primary-list button[data-tv-provider=tvbrasil][data-tv-embed=tvbrasil]", text: "Ver señal"
    assert_select ".tv-external-list a[href='https://tvbrasil.ebc.com.br/webtv/']", count: 0
    assert_select "svg a.can-play[href='/tv?pais=BR']"
    assert_select "iframe", count: 0
    assert_equal "frame-src https://aovivo.ebc.com.br/embed-tvbrasil.html https://www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html", response.headers["Content-Security-Policy"].split(";").first
  end
  test "empty country and malformed country remain honest; direct configuration never preloads" do
    profile = Profile.create!(name: "TV fixture local")
    post sign_in_path, params: { profile_id: profile.id }
    TelevisionChannel.create!(country: "CV", name: "Synthetic fixture", official_url: "https://example.com/cv")
    get "/tv", params: { pais: "CV" }, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "#tv-country-title", text: "Cabo Verde"
    assert_select ".tv-no-geometry"
    assert_select ".tv-external-list", text: /Synthetic fixture/
    get "/tv", params: { pais: "AQ" }, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select ".tv-empty", text: /no hay señales/
    assert_select ".tv-channel-list", count: 0
    get "/tv", params: { pais: ["AR", "ES"] }
    assert_response :not_found
    get "/tv", params: { pais: "ZZ" }
    assert_response :not_found
    TelevisionChannel.create!(country: "AR", name: "Authorized fixture", official_url: "https://example.com/channel",
      stream_url: "https://example.com/fixture.m3u8", authorized: true)
    get "/tv", params: { pais: "AR" }, headers: { "Accept-Language" => "es" }
    assert_response :success
    assert_select "button[data-tv-stream='https://example.com/fixture.m3u8'][data-tv-mime='application/vnd.apple.mpegurl']", text: "Ver señal"
    assert_select "video[preload=none][hidden][src]", count: 0
    assert_select "video[preload=none][hidden]", count: 1
    assert_includes response.headers["Content-Security-Policy"], "media-src 'self' https://example.com"
    assert_equal "frame-src https://www.youtube.com/embed/", response.headers["Content-Security-Policy"].split(";").first
    assert_select "iframe, video[src], source[src], img[src^='https://']", count: 0
    assert_select ".tv-channel-list a[href='https://example.com/channel'][rel='noopener noreferrer']"
    get "/tv", params: { pais: "ES" }
    assert_select "[data-tv-stream], video[src]", count: 0
  end

end
