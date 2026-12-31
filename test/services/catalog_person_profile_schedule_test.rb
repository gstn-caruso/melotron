require "test_helper"

class CatalogPersonProfileScheduleTest < ActiveSupport::TestCase
  def identity(qid) = ScreenPersonIdentity.parse("provider" => "wikidata", "id" => qid)

  test "a stable cursor survives changed featured order and missing prior identity" do
    schedule = CatalogPersonProfileSchedule.new
    pending = [identity("Q20"), identity("Q10"), identity("Q30")].map { |person| [person, 0] }
    assert_equal "Q20", schedule.take(pending).id
    revived = CatalogPersonProfileSchedule.new(schedule.checkpoint)
    pending = [identity("Q10"), identity("Q40"), identity("Q30")].map { |person| [person, 0] }
    assert_equal "Q30", revived.take(pending).id
    assert_equal "Q40", revived.take(pending).id
    assert_equal "Q10", revived.take(pending).id
    assert_nil revived.take(pending)
  end

  test "new biographies receive priority without starving partial established profiles" do
    cursor = {}
    turns = 4.times.map do
      schedule = CatalogPersonProfileSchedule.new(cursor)
      pending = [[identity("Q10"), 0], [identity("Q20"), 1], [identity("Q30"), 2]]
      person = schedule.take(pending)
      cursor = schedule.checkpoint
      person.id
    end
    assert_equal %w[Q10 Q20 Q10 Q30], turns
    refute CatalogPersonProfileSchedule.valid_checkpoint?({ "slot" => 9, "after" => {} })
    refute CatalogPersonProfileSchedule.valid_checkpoint?({ "slot" => 0, "after" => { "0" => "/tmp/unsafe" } })
    refute CatalogPersonProfileSchedule.valid_checkpoint?({ "slot" => 0, "after" => { "9" => "Q10" } })
  end
end
