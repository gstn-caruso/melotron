require "test_helper"

class PublicWorkResearchAttemptTest < ActiveSupport::TestCase
  include MelotronCodexSaga
  TOKENS = {"inputTokens"=>581,"cachedInputTokens"=>0,"outputTokens"=>19,"reasoningOutputTokens"=>0,"totalTokens"=>600}.freeze
  Model = Struct.new(:result, :attempt_metrics, :calls, :error) do
    def enabled? = true
    def allows?(reference) = reference.start_with?("movie:")
    def generate(reference:)
      calls << reference
      raise error if error
      result
    end
  end

  test "stores actual official counters per attempt, unknown remains null, and preserves prior valid dossier on failure" do
    now = Time.utc(2026,12,30)
    packet = {"seed_qid"=>"Q1","seed_title"=>"Public seed","recommendations"=>[]}
    metrics = {"turn_started"=>true,"tokens"=>TOKENS}
    model = Model.new(packet, metrics, [], nil)
    assert PublicWorkResearch.refresh(kind:"movie", seed_id:"tt1000001", model:model, signature:"entity:a", now:now, ttl:30.days)
    row = PublicWorkResearch.sole
    attempt = row.attempts.sole
    assert_equal "completed", attempt.state
    assert_equal TOKENS, attempt.tokens
    assert_equal true, attempt.turn_started
    assert_nil PublicWorkResearch.refresh(kind:"movie", seed_id:"tt1000001", model:model, signature:"entity:a", now:now+1.day, ttl:30.days)
    assert_equal 1, row.attempts.count
    model.attempt_metrics = {"turn_started"=>true,"tokens"=>nil}
    model.error = Uncertain.new
    refute PublicWorkResearch.refresh(kind:"movie", seed_id:"tt1000001", model:model, signature:"entity:b", now:now+31.days, ttl:30.days)
    assert_equal packet, row.reload.publication
    failed = row.attempts.order(:id).last
    assert_equal "failed", failed.state
    assert_equal true, failed.turn_started
    assert_nil failed.tokens
    assert_nil PublicWorkResearch.refresh(kind:"movie", seed_id:"tt1000001", model:model, signature:"entity:c", now:now+62.days, ttl:30.days)
    assert_equal 2, row.attempts.count
  end

  test "transport without receipt cannot attribute zero tokens or assert a started turn" do
    model = Model.new(nil, nil, [], Unavailable.new)
    refute PublicWorkResearch.refresh(kind:"movie",seed_id:"tt1000002",model:model,signature:"entity:b")
    attempt = PublicWorkResearchAttempt.sole
    assert_equal "failed", attempt.state
    assert_nil attempt.turn_started
    assert_nil attempt.tokens
  end
end
