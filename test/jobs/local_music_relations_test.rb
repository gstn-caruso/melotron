require "test_helper"
require "tmpdir"

class LocalMusicRelationsTest < ActiveJob::TestCase
  class FakeModel
    attr_reader :calls
    def initialize(change:nil,fail:false)
      @calls=[];@change=change;@fail=fail
    end
    def allows?(_) = true
    def generate(input)
      @calls << input.signature
      @change&.call
      raise MelotronCodexSaga::Unavailable if @fail
      {"selections"=>[{"ref"=>input.candidates.first.fetch("ref"),"evidence"=>[0]}]}
    end
  end

  test "coalesced dirty intent, no regeneration for unchanged metadata, and fail closed if evidence changes during response" do
    with_source do |source|
      seed=album(source,"Uno","Band")
      candidate=album(source,"Dos","Other")
      plan=LocalMusicRelationPlan.create!(source_key:source.key,reference:LocalMusicRelationsInput.reference(seed))
      assert_enqueued_jobs 1 do
        plan.mark_dirty!
        plan.mark_dirty!
      end
      token=plan.reload.request_token
      model=FakeModel.new
      GenerateLocalMusicRelationsJob.new.perform(plan.id,token,model:model)
      assert_equal "completed",plan.reload.state
      assert_equal 1,model.calls.size
      assert_equal candidate,LocalMusicRelationPlan.cards_for(seed.reload,source:source).sole.first
      plan.mark_dirty!
      assert_empty LocalMusicRelationPlan.cards_for(seed,source:source)
      GenerateLocalMusicRelationsJob.new.perform(plan.id,plan.reload.request_token,model:model)
      assert_equal 1,model.calls.size
      candidate.record_catalog_metadata("embedded",{"genres"=>["Metal"],"tags"=>["Studio"]})
      seed.record_catalog_metadata("embedded",{"genres"=>["Metal"],"tags"=>["Studio"]})
      plan.mark_dirty!
      changed=FakeModel.new(change:->{candidate.update!(available:false)})
      GenerateLocalMusicRelationsJob.new.perform(plan.id,plan.reload.request_token,model:changed)
      assert_empty LocalMusicRelationPlan.cards_for(seed.reload,source:source)
      assert_equal "pending",plan.reload.state
      failing=FakeModel.new(fail:true)
      candidate.update!(available:true)
      GenerateLocalMusicRelationsJob.new.perform(plan.id,plan.request_token,model:failing)
      assert_equal "failed",plan.reload.state
      plan.mark_dirty!
      assert_equal "failed",plan.reload.state
      assert_empty LocalMusicRelationPlan.cards_for(seed.reload,source:source)
    end
  end

  test "actual metadata signals coalesce after commit and unchanged or activity-only writes do not enqueue" do
    with_source do |source|
      seed=album(source,"Uno","Band")
      candidate=album(source,"Dos","Other")
      keys=%w[MELOTRON_LOCAL_MUSIC_RELATIONS_ENABLED MELOTRON_LOCAL_MUSIC_RELATIONS_SOCKET MELOTRON_LOCAL_MUSIC_RELATIONS_PILOT]
      old=ENV.to_h.slice(*keys)
      ENV.update(keys[0]=>"1",keys[1]=>"/fake.sock",keys[2]=>LocalMusicRelationsInput.reference(seed))
      assert_enqueued_jobs 1 do
        seed.record_catalog_metadata("embedded",{"genres"=>["Metal"],"tags"=>["Studio"]})
        candidate.record_catalog_metadata("embedded",{"genres"=>["Metal"],"tags"=>["Studio"]})
      end
      plan=LocalMusicRelationPlan.sole
      model=FakeModel.new
      GenerateLocalMusicRelationsJob.new.perform(plan.id,plan.request_token,model:model)
      assert_equal "completed",plan.reload.state
      assert_no_enqueued_jobs do
        candidate.record_catalog_metadata("embedded",{"genres"=>["Metal"],"tags"=>["Studio"]})
        seed.touch
      end
      # Simulate a lost callback after a direct data change. Recovery reads
      # current evidence, does not repeat an unchanged completed inference.
      assert_no_enqueued_jobs { RecoverLocalMusicRelationsJob.perform_now }
      candidate.update_columns(artist:"Changed")
      assert_enqueued_jobs(1) { RecoverLocalMusicRelationsJob.perform_now }
      assert_equal "pending",plan.reload.state
    ensure
      keys.each { |key| ENV[key]=old[key] } if keys
    end
  end

  test "homonymous artists have no false same-artist evidence; exact IDs and nominal names are distinct" do
    with_source do |source|
      seed=album(source,"Uno","Homónimos")
      other=album(source,"Dos","Homónimos")
      same=album(source,"Tres","Alias")
      unknown=album(source,"Cuatro","Homónimos")
      id_a="10000000-0000-4000-8000-000000000001"
      id_b="10000000-0000-4000-8000-000000000002"
      [[seed,id_a],[other,id_b],[same,id_a]].each do |entry,id|
        entry.record_catalog_metadata("embedded",{})
        entry.record_catalog_metadata("musicbrainz",{"credits"=>{"artist"=>[{"name"=>entry.artist,"musicbrainz_id"=>id}]}})
      end
      unknown.record_catalog_metadata("embedded",{})
      # The projected credit may come from NFO first; recover the verified
      # MBID only if the effective name still agrees.
      seed.update!(nfo_metadata:{"credits"=>{"artist"=>[{"name"=>"Homónimos"}]}})
      input=LocalMusicRelationsInput.new(source:source,entry:seed.reload)
      assert_equal [LocalMusicRelationsInput.reference(same)],input.candidates.pluck("ref")
      assert_equal "artist",input.candidates.sole["facts"].sole["type"]
      [seed,other,unknown].each { |entry| entry.record_catalog_metadata("embedded",{"genres"=>["Metal"]}) }
      input=LocalMusicRelationsInput.new(source:source,entry:seed.reload)
      other_facts=input.candidates.find { |c| c["ref"]==LocalMusicRelationsInput.reference(other) }.fetch("facts")
      assert_equal ["genre"],other_facts.pluck("type")
      unknown_facts=input.candidates.find { |c| c["ref"]==LocalMusicRelationsInput.reference(unknown) }.fetch("facts")
      assert_includes unknown_facts.pluck("type"),"artist_name"
      refute_includes unknown_facts.pluck("type"),"artist"
      seed.store_manual_metadata!({"credits"=>{"artist"=>[{"name"=>"Homónimos"}]}})
      input=LocalMusicRelationsInput.new(source:source,entry:seed.reload)
      refute input.candidates.any? { |c| c["ref"]==LocalMusicRelationsInput.reference(same) }
      refute input.candidates.flat_map { |c| c["facts"] }.any? { |f| f["type"]=="artist" }
    end
  end

  private
  def with_source
    old=ENV["MELOTRON_MEDIA_SOURCE"]
    Dir.mktmpdir do |dir|
      ENV["MELOTRON_MEDIA_SOURCE"]=dir
      yield MediaSource.new
    end
  ensure
    ENV["MELOTRON_MEDIA_SOURCE"]=old
  end

  def album(source,title,artist)
    entry=MediaCollection.create!(kind:"album",source_key:source.key,relative_path:title,category:"Música",title:title,artist:artist,year:1994,search_text:title,scan_token:"scan")
    entry.record_catalog_metadata("embedded",{"genres"=>["Metal"]})
    entry.reload
  end
end
