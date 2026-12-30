require "test_helper"
require "tmpdir"

class EnrichCatalogMetadataJobTest < ActiveJob::TestCase
  test "music-only job uses the existing source and cooldown, preserving video and schedule" do
    keys = %w[MELOTRON_MEDIA_SOURCE MELOTRON_DAILY_ENRICHMENT_ENABLED MELOTRON_CATALOG_IDENTITY_DISCOVERY_ENABLED]
    old = ENV.to_h.slice(*keys)
    Dir.mktmpdir do |dir|
      ENV.update("MELOTRON_MEDIA_SOURCE"=>dir,"MELOTRON_DAILY_ENRICHMENT_ENABLED"=>"1","MELOTRON_CATALOG_IDENTITY_DISCOVERY_ENABLED"=>"1")
      source = MediaSource.new
      state = Rails.root.join("storage","catalog-enrichment-#{source.key}.json")
      File.write(state,{"musicbrainz"=>1.hour.from_now.to_i,"next_slot"=>5,"identity_mode"=>true}.to_json)
      album = MediaCollection.create!(kind:"album",source_key:source.key,relative_path:"album",category:"Música",title:"Disco",artist:"Artista",year:1994,search_text:"disco",scan_token:"scan")
      track = MediaItem.create!(kind:"track",source_key:source.key,media_collection:album,relative_path:"album/track.flac",category:"Música",title:"Tema",artist:"Artista",disc:1,track:1,byte_size:1,file_modified_at:Time.current,search_text:"tema",scan_token:"scan")
      MediaFileMetadata.create!(media_item:track,byte_size:track.byte_size,file_modified_at:track.file_modified_at,data:{"format"=>{"tags"=>{"GENRE"=>"Metal"}}})
      film = MediaItem.create!(kind:"movie",source_key:source.key,relative_path:"film.mp4",category:"Películas",title:"Faro",year:2020,byte_size:2,file_modified_at:Time.current,search_text:"faro",scan_token:"scan")
      original_state = JSON.parse(File.read(state))
      result = EnrichCatalogMetadataJob.perform_now(music_only:true,limit:10,requests:3)
      assert_equal 2,result[:inspected]
      assert_empty result[:requests]
      assert_equal ["Metal"],album.reload.catalog_genres
      assert_equal ["Metal"],track.reload.catalog_genres
      assert_empty film.reload.imported_metadata
      assert_equal original_state,JSON.parse(File.read(state))
      assert_equal 0,EnrichCatalogMetadataJob.perform_now(music_only:true,limit:10,requests:3)[:inspected]
    ensure
      state&.delete if state&.exist?
    end
  ensure
    keys.each { |key| ENV[key]=old[key] }
  end
end
