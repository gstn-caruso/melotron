require "test_helper"
require "tmpdir"

class MovieDetailHierarchyTest < ActionDispatch::IntegrationTest
  setup do
    @previous_source=ENV["MELOTRON_MEDIA_SOURCE"]
    @root=Dir.mktmpdir("movie-detail-layout")
    ENV["MELOTRON_MEDIA_SOURCE"]=@root
    @source=MediaSource.new
    @movie=MediaItem.create!(source_key:@source.key,kind:"movie",category:"Películas",relative_path:"Películas/Faro.mp4",
      title:"Faro",year:2001,description:"Una historia sintética de una exploración.",search_text:"faro",byte_size:1,file_modified_at:Time.current,scan_token:"fixture",
      nfo_metadata:{"genres"=>["Crime","Drama"],"credits"=>{"director"=>[{"name"=>"Dirección de prueba"}],"cast"=>[{"name"=>"Reparto de prueba"}]},"tags"=>["Archive"]})
    @movie.create_imdb_title_match!(imdb_id:"tt1234567",media_identity:@movie.imdb_match_identity,rating:8.1)
    @movie.record_catalog_metadata("imdb",{"match_identity"=>@movie.imdb_match_identity,"start_year"=>2001,"original_title"=>"Faro","runtime_minutes"=>95,"num_votes"=>200,"genres"=>["Drama"]},input_id:"tt1234567")
    @profile=Profile.create!(name:"Fixture")
    @profile.media_activities.create!(media_item:@movie,position:12,duration:100,played_at:Time.current,favorite:true)
    post sign_in_path,params:{profile_id:@profile.id}
  end

  teardown do
    ENV["MELOTRON_MEDIA_SOURCE"]=@previous_source
    FileUtils.remove_entry(@root)
  end

  test "the film detail has primary playback focus and a compact contextual header; useful details remain below" do
    get media_item_path(@movie),headers:{"Accept-Language"=>"es"}
    assert_response :success
    assert_select ".movie-detail > .movie-intro.movie-theme--suspense > header.movie-overview h1",text:"Faro"
    assert_select ".movie-intro > .movie-information > .catalog-details",count:1
    assert_select ".movie-detail > .movie-participation #comunidad",count:1
    assert_select ".movie-overview .detail-meta",text:/2001.*1 h 35 min.*Crime.*Drama/
    assert_select ".movie-overview .screen-score strong",text:/8[.,]1\/10/
    assert_select ".movie-overview .imdb-votes",text:/200 votos/
    assert_select ".movie-overview .movie-primary-actions > a.button-primary[data-remote-focus][href=?]",media_item_path(@movie,reproducir:1),text:/Continuar/
    assert_select ".movie-overview [data-remote-focus]",count:1
    assert_select ".movie-overview > .back-link:not([hidden])",count:0
    assert_select ".movie-overview a[data-remote-back-fallback][hidden][href=?]",catalog_home_path
    assert_select ".movie-primary-actions .favorite-button.icon-button[aria-label]"
    assert_select ".movie-primary-actions .personal-collection-picker, .movie-primary-actions .collection-action-icon",count:0
    assert_select ".movie-more-actions",count:0
    assert_select ".movie-overview .movie-director",text:/Dirección de prueba/
    assert_select ".movie-overview .detail-description",text:/Una historia sintética/
    assert_select ".movie-overview .screen-primary-actions#watch-status[data-watched=false] [data-watch-toggle].watch-toggle[aria-pressed=false]", text: /No visto/
    assert_select ".movie-overview #watch-status-heading", count: 0
    assert_select ".movie-information .catalog-details dd",text:/Reparto de prueba/
    assert_select ".movie-information .catalog-details dt",text:"Dirección",count:0
    assert_select ".movie-information .catalog-credit-sources",count:0
    assert_select ".movie-information > .catalog-details dd",text:"1 h 35 min"
    assert_select ".movie-information > .catalog-details > dl.catalog-credits",count:1
    assert_select ".movie-information #catalog-details-title",count:0
    assert_select ".movie-information dl.catalog-credits > div:first-child dt",text:"Título original"
    assert_select ".movie-participation #comunidad"
    assert_select ".movie-participation #resena",count:0
    assert_select ".movie-detail > .screen-file-details",count:0
    assert_select ".movie-information dl.catalog-credits > div:last-child dd",text:"MP4"
    assert_select ".movie-detail > .shelf:last-child[aria-labelledby=related-media-title]",count:1
  end

  test "native reaction forms are scoped to profile, toggle current state and restore hidden movies" do
    get media_item_path(@movie), headers: {"Accept-Language"=>"es"}
    assert_response :success
    assert_select ".movie-reactions .movie-preference-form[action=?]", movie_preference_path(@movie), count: 3 do
      assert_select "input[name=_method][value=patch]"
      assert_select "input[name=profile_id][value=?]", @profile.id.to_s
    end
    assert_select ".movie-reactions button[aria-label='Me gusta'][aria-pressed=false]"
    assert_select ".movie-reactions button[aria-label='No me gusta'][aria-pressed=false]"
    assert_select ".movie-reactions button[aria-label='Ocultar Faro']"
    patch movie_preference_path(@movie), params: {operation:"like",profile_id:@profile.id}
    follow_redirect!
    assert_select ".movie-reactions button[aria-pressed=true]", count: 2 # includes existing favourite
    assert_select ".movie-reactions .movie-preference-button[aria-pressed=true]", count: 1
    patch movie_preference_path(@movie), params: {operation:"dislike",profile_id:@profile.id}
    follow_redirect!(headers: {"Accept-Language"=>"es"})
    assert_select ".movie-reactions button[aria-label='No me gusta'][aria-pressed=true]"
    assert_select ".movie-reactions button[aria-label='Me gusta'][aria-pressed=false]"
    patch movie_preference_path(@movie), params: {operation:"hide",profile_id:@profile.id}
    assert_redirected_to browse_path(tipo: "movies", carpeta: "Películas")
    get media_item_path(@movie), headers: {"Accept-Language"=>"es"}
    assert_select ".movie-hidden-status", text: "Oculta de tu catálogo"
    assert_select ".movie-reactions button[aria-label='Volver a mostrar Faro']"
    patch movie_preference_path(@movie), params: {operation:"restore",profile_id:@profile.id}
    assert_redirected_to media_item_path(@movie)
    get media_item_path(@movie), headers: {"Accept-Language"=>"es"}
    assert_select ".movie-hidden-status", count: 0
    assert_select ".movie-reactions button[aria-label='Ocultar Faro']"
    assert_select ".movie-reactions button[aria-label='No me gusta'][aria-pressed=true]"
  end

  test "file details humanize standard resolution with proven scan type, never guessing from size or stale metadata" do
    saved=@movie.create_file_metadata!(byte_size:@movie.byte_size,file_modified_at:@movie.file_modified_at,data:{
      "streams"=>[
        {"codec_type"=>"video","codec_name"=>"hevc","width"=>3840,"height"=>2160,"bit_rate"=>"12000000"},
        {"codec_type"=>"video","codec_name"=>"h264","width"=>1920,"height"=>1080,"field_order"=>"tt"},
        {"codec_type"=>"video","codec_name"=>"h264","width"=>1920,"height"=>1080,"field_order"=>"progressive"},
        {"codec_type"=>"video","codec_name"=>"h264","width"=>1280,"height"=>720},
        {"codec_type"=>"video","codec_name"=>"h264","width"=>1280,"height"=>720,"field_order"=>"progressive"},
        {"codec_type"=>"video","codec_name"=>"h264","width"=>1920,"height"=>800,"field_order"=>"progressive"},
        {"codec_type"=>"video","codec_name"=>"mjpeg","width"=>500,"height"=>750,"disposition"=>{"attached_pic"=>1}},
        {"codec_type"=>"audio","codec_name"=>"aac","channels"=>6,"bit_rate"=>"384000"},
        {"codec_type"=>"subtitle","codec_name"=>"subrip"}
      ]})
    get media_item_path(@movie),headers:{"Accept-Language"=>"es"}
    assert_response :success
    assert_select ".movie-information dl > div > dd",text:/HEVC · 4K UHD · 12 Mb\/s.*H264 · Full HD \(1080i\).*H264 · Full HD \(1080p\).*H264 · HD \/ H264 · HD \(720p\).*1920 × 800/
    assert_select ".movie-information dl > div > dd",text:"AAC · 6 canales · 384 kb/s"
    assert_select ".movie-information dl > div > dd",text:/MJPEG|SUBRIP/,count:0
    saved.update!(byte_size:saved.byte_size+1)
    get media_item_path(@movie),headers:{"Accept-Language"=>"es"}
    assert_response :success
    assert_select ".movie-information dl > div > dt",text:/\A(?:Video|Audio)\z/,count:0
    assert_select ".movie-information dl > div > dd",text:"MP4"
  end

  test "a movie reached from its saga keeps the precise remote destination without a visible back row" do
    other=MediaItem.create!(source_key:@source.key,kind:"movie",category:"Películas",relative_path:"Películas/Other.mp4",
      title:"Other",search_text:"other",byte_size:1,file_modified_at:Time.current,scan_token:"fixture")
    saga=CatalogSaga.create!(source_key:@source.key,root_path:"Películas/Fixture saga",title:"Fixture Saga")
    [@movie,other].each { |entry| saga.members.create!(media_item:entry,role:"movie",evidence:"manual") }
    origin=catalog_home_path(anchor:"catalog_saga_#{saga.id}")
    get media_item_path(@movie,saga:saga.id,return_url:origin)
    assert_response :success
    assert_select ".movie-overview > .back-link:not([hidden])",count:0
    assert_select ".movie-overview a[data-remote-return-exact][data-remote-back-fallback][hidden][href=?]",
      catalog_saga_path(saga,return_url:origin,anchor:"saga-movie_media_item_#{@movie.id}")
    assert_select ".movie-primary-actions a[data-remote-focus][href=?]",media_item_path(@movie,reproducir:1,saga:saga.id,return_url:origin)
  end

  test "after playback the rating link opens the shared discussion, never a removed private review anchor" do
    @profile.media_activities.find_by!(media_item:@movie).update!(completed:true,completed_at:Time.current)
    get media_item_path(@movie,reproducir:1)
    assert_response :success
    assert_select "a[data-after-playback][href=?]:not([hidden])",media_item_path(@movie,anchor:"comunidad")
    get media_item_path(@movie)
    assert_response :success
    assert_select "#comunidad .discussion-rating",count:1
    assert_select "#resena",count:0
  end

  test "the deterministic theme follows effective genres; other detail types and playback are unchanged" do
    @movie.store_manual_metadata!({"genres"=>["Sci-Fi"]})
    get media_item_path(@movie)
    assert_select "header.movie-theme--sci-fi-fantasy"
    @movie.store_manual_metadata!({"genres"=>["Desconocido"]})
    get media_item_path(@movie)
    assert_select "header.movie-theme--neutral"
    episode=MediaItem.create!(source_key:@source.key,kind:"episode",category:"Series",relative_path:"Series/Fixture.mp4",
      title:"Fixture",search_text:"fixture",byte_size:1,file_modified_at:Time.current,scan_token:"fixture")
    get media_item_path(episode)
    assert_response :success
    assert_select ".movie-detail",count:0
    assert_select "header.screen-overview"
    # The separate playback branch retains its video player; no playback request is made.
    get media_item_path(@movie,reproducir:1)
    assert_response :success
    assert_select ".movie-detail",count:0
    assert_select "video"
  end
end
