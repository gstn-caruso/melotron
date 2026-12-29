require "test_helper"

class CatalogSectionPublicationTest < ActiveSupport::TestCase
  test "published lookup excludes future periods and seeks older valid plans in bounded pages" do
    travel_to Time.zone.local(2026, 12, 15, 12) do
      common = { source_key: "synthetic-section-source", surface: "home", locale: "es", generated_at: Time.current,
        state: "completed", published_model: MelotronCodexSaga::SectionProtocol::MODEL,
        published_version: MelotronCodexSaga::SectionProtocol::VERSION }
      valid = { "sections" => [{ "key" => "home:movies", "variant" => "compact", "entries" => ["item:1"] }] }
      future = { "sections" => [{ "key" => "home:movies", "variant" => "featured_grid", "entries" => ["item:2"] }] }
      CatalogSectionPlan.create!(common.merge(period: Date.new(2027, 1, 1), published_payload: future))
      6.times do |month|
        CatalogSectionPlan.create!(common.merge(period: Date.new(2026, 12, 1) << month,
          published_payload: { "sections" => [{ "key" => "home:movies", "variant" => "invalid", "entries" => ["item:1"] }] }))
      end
      CatalogSectionPlan.create!(common.merge(period: Date.new(2026, 6, 1), published_payload: valid))
      queries = []
      subscriber = lambda do |_name, _started, _finish, _id, payload|
        sql = payload[:sql]
        queries << sql if sql.match?(/SELECT.*catalog_section_plans/i)
      end
      actual = ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
        CatalogSectionPlan.published_for(source_key: common.fetch(:source_key), surface: "home", locale: "es")
      end
      assert_equal valid, actual
      assert_equal 2, queries.size
      assert queries.all? { |query| query.include?("LIMIT") }
      assert queries.last.include?("period <")
    end
  end
end
