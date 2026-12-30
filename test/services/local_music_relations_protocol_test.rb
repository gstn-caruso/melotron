require "test_helper"
require Rails.root.join("lib/melotron_codex_saga/local_music_relations_protocol")

class LocalMusicRelationsProtocolTest < ActiveSupport::TestCase
  C=MelotronCodexSaga::LocalMusicRelationsProtocol
  test "only existing local references and observed facts; no artist flood or arbitrary reason" do
    seed={"ref"=>"collection:1","title"=>"Seed","artist"=>"Band","year"=>1994}
    candidates=(2..5).map { |id| {"ref"=>"collection:#{id}","title"=>"Album #{id}","artist"=>"Other","year"=>1994,"facts"=>[{"type"=>"genre","value"=>"Metal"}]} }
    data=C.inventory(C.request(seed:seed,candidates:candidates))
    valid={"selections"=>[{"ref"=>"collection:2","evidence"=>[0]},{"ref"=>"collection:3","evidence"=>[0]}]}
    assert_equal valid,C.validate_result(data,valid)
    assert_equal "Comparte el género Metal.",C.reason(candidates.first["facts"])
    assert_raises(MelotronCodexSaga::Unavailable){ C.validate_result(data,{"selections"=>[{"ref"=>"item:99","evidence"=>[0]}]}) }
    assert_raises(MelotronCodexSaga::Unavailable){ C.validate_result(data,{"selections"=>valid["selections"]+[{"ref"=>"collection:4","evidence"=>[0]}]}) }
    assert_raises(MelotronCodexSaga::Unavailable){ C.validate_result(data,{"selections"=>[{"ref"=>"collection:2","evidence"=>[1]}]}) }
    assert_raises(MelotronCodexSaga::Unavailable){ C.validate_result(data,{"selections"=>[{"ref"=>"collection:2","evidence"=>[0],"reason"=>"inventado"}]}) }
  end
end
