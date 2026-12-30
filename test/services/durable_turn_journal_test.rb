require "test_helper"
require "tmpdir"
require Rails.root.join("lib/melotron_codex_saga/app_server")
require Rails.root.join("lib/melotron_codex_saga/durable_turn_journal")

class DurableTurnJournalTest < ActiveSupport::TestCase
  include MelotronCodexSaga

  EPOCH = { "pid" => 10, "boot_id" => "12345678-1234-1234-1234-123456789abc", "start_ticks" => 1024 }.freeze
  DIGEST = "a" * 64

  def with_journal
    Dir.mktmpdir("melotron-turn-test") do |dir|
      path = File.join(dir, "turns.jsonl")
      header = { "event" => "reviewed_start", "version" => 1, "historical" => { "attempt_id" => 15, "outcome" => "indeterminate" },
        "admissions_paused_attested" => true, "observations" => observations }
      File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) { |file| file.puts(header.to_json) }
      yield path
    end
  end

  def observations
    [0, 2].map do |offset|
      { "epoch" => EPOCH, "observed_at" => Time.utc(2026,12,30,20,30,offset).iso8601, "active_turns" => 0, "queued_requests" => 0, "pending_requests" => 0, "in_flight_requests" => 1 }
    end
  end

  test "two zeros do not authorize reconciliation without a maintenance attestation and exact common epoch" do
    refute RecoveryEvidence.valid?(observations, admissions_paused_attested: false)
    refute RecoveryEvidence.valid?([observations.first, observations.last.merge("epoch" => EPOCH.merge("pid" => 11))], admissions_paused_attested: true)
    refute RecoveryEvidence.valid?([observations.first, observations.last.merge("active_turns" => 1)], admissions_paused_attested: true)
    refute RecoveryEvidence.valid?([observations.first, observations.last.merge("in_flight_requests" => 2)], admissions_paused_attested: true)
    refute RecoveryEvidence.valid?([observations.first, observations.last.merge("observed_at" => Time.utc(2026,12,30,20,31,0).iso8601)], admissions_paused_attested: true)
    assert RecoveryEvidence.valid?(observations, admissions_paused_attested: true)
  end

  test "missing or uncertain journal fails closed across process recreation, no overwrite or implicit recovery" do
    with_journal do |path|
      assert_raises(Unavailable) { DurableTurnJournal.new(path + ".missing") }
      journal = DurableTurnJournal.new(path)
      journal.permit!
      intent = journal.start(epoch: EPOCH, thread: "fixture-thread", digest: DIGEST)
      journal.close
      journal = DurableTurnJournal.new(path)
      assert_raises(Unavailable) { journal.permit! }
      assert_raises(Unavailable) { journal.start(epoch: EPOCH, thread: "unrelated", digest: DIGEST) }
      journal.acknowledge(intent, turn: "fixture-turn")
      assert_raises(Unavailable) { journal.terminal(intent, turn: "wrong-turn", status: "completed") }
      journal.close
      assert_includes File.read(path), '"event":"intent"'
      refute_includes File.read(path), "wrong-turn"
    end
  end

  test "exact terminal event is durable; failed and interrupted are terminal but do not become success" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      intent = journal.start(epoch: EPOCH, thread: "fixture-thread", digest: DIGEST)
      journal.acknowledge(intent, turn: "fixture-turn")
      journal.terminal(intent, turn: "fixture-turn", status: "interrupted")
      journal.close
      journal = DurableTurnJournal.new(path)
      journal.permit!
      assert_includes File.read(path), '"status":"interrupted"'
      journal.hold!("operator_review")
      journal.close
      journal = DurableTurnJournal.new(path)
      assert_raises(Unavailable) { journal.permit! }
      journal.close
    end
  end
  class Channel
    attr_reader :requests
    def initialize(path, secondary: { "usedPercent" => 2 }, failure: nil)
      @path, @secondary, @failure = path, secondary, failure
      @requests, @messages = [], []
    end

    def send_message(message)
      @requests << message
      if message.key?(:error)
        sleep(5) if @failure == :slow_callback_rejection
        return
      end
      method = message[:method]
      value = case method
      when "initialize" then {}
      when "initialized" then return
      when "account/read" then { "account" => { "type" => "chatgpt" } }
      when "account/rateLimits/read"
        { "accountId" => "fake", "ordinaryUsageAllowed" => true, "rateLimits" => {
          "primary" => {"usedPercent" => 1}, "secondary" => @secondary, "spendControlReached" => false,
          "rateLimitReachedType" => nil, "credits" => {"hasCredits" => false, "unlimited" => false, "balance" => "0"} } }
      when "thread/start"
        { "thread" => { "id" => "fake-thread", "ephemeral" => true }, "isolatedDynamicTools" => true,
          "model" => message[:params][:model], "modelProvider" => "openai", "approvalPolicy" => "never",
          "sandbox" => { "type" => "readOnly", "networkAccess" => false }, "environments" => [] }
      when "turn/start"
        raise "turn/start sent before durable intent" unless File.read(@path).include?('"event":"intent"')
        return if @failure == :missing_ack
        { "turn" => {"id" => "fake-turn"} }
      when "turn/interrupt"
        if @failure == :late_terminal
          @messages << {"method" => "turn/completed", "params" => {"threadId" => "fake-thread",
            "turn" => {"id" => "fake-turn", "status" => "interrupted"}}}
        end
        {}
      else raise "unexpected method"
      end
      @messages << {"id" => message[:id], "result" => value}
      if method == "turn/start"
        @messages << {"method" => "item/completed", "params" => {"threadId" => "fake-thread", "turnId" => "fake-turn",
          "item" => {"type" => "agentMessage", "phase" => "final_answer",
            "text" => {"summary" => "Fixture", "cover" => nil, "works" => [{"ref" => "item:1", "role" => "movie"}]}.to_json} }}
        return if [:missing_terminal, :late_terminal].include?(@failure)
        if @failure == :conflicting_terminal
          @messages << {"method" => "turn/completed", "params" => {"threadId" => "fake-thread", "turnId" => "different-turn",
            "turn" => {"id" => "fake-turn", "status" => "completed"}}}
        end
        @messages << {"method" => "turn/completed", "params" => {"threadId" => "fake-thread",
          "turn" => {"id" => "fake-turn", "status" => "completed"}}}
        late_event = case @failure
        when :late_callback, :slow_callback_rejection
          {"id" => "callback", "method" => "item/commandExecution/requestApproval", "params" => {"threadId" => "fake-thread", "turnId" => "fake-turn"}}
        when :late_tool
          {"method" => "item/completed", "params" => {"threadId" => "fake-thread", "turnId" => "fake-turn", "item" => {"type" => "commandExecution"}}}
        when :late_malformed_terminal
          {"method" => "turn/completed", "params" => {"threadId" => "fake-thread", "turn" => []}}
        when :late_conflicting_terminal
          {"method" => "turn/completed", "params" => {"threadId" => "fake-thread", "turn" => {"id" => "fake-turn", "status" => "failed"}}}
        when :unrelated_event
          {"method" => "item/completed", "params" => {"threadId" => "another-thread", "turnId" => "another-turn", "item" => {"type" => "commandExecution"}}}
        end
        @messages << late_event if late_event
      end
    end

    def receive
      unless @messages.empty?
        message = @messages.shift
        @terminal_seen = true if message["method"] == "turn/completed"
        return message
      end
      sleep(5) if @terminal_seen && @failure != :late_disconnect
      raise MelotronCodexSaga::Unavailable
    end
    def close = nil
  end

  def provider(channel, journal, epoch: EPOCH)
    AppServer.new(quota: IncludedQuota.new(account:"fake", verified:true), journal: journal,
      epoch_resolver: ->(_client) { epoch }, channel_factory: -> { channel })
  end

  def inventory
    { "title" => "Fixture", "cover_candidates" => [], "episodes_by_season" => {}, "extra_count" => 0, "works" => [{"ref" => "item:1", "title" => "Fixture movie", "role" => "movie", "evidence" => "same_root_movie"}] }
  end

  test "a missing secondary window sends no turn and writes no intent" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path, secondary: nil)
      assert_raises(UnverifiedQuotaWindow) { provider(channel, journal).generate(inventory) }
      assert_empty channel.requests.select { |item| %w[thread/start turn/start].include?(item[:method]) }
      refute_includes File.read(path), '"event":"intent"'
      journal.close
    end
  end

  test "an unacknowledged turn and an interrupted-without-receipt turn survive reopen and cannot initiate another" do
    [:missing_ack, :missing_terminal].each do |failure|
      with_journal do |path|
        journal = DurableTurnJournal.new(path)
        channel = Channel.new(path, failure: failure)
        assert_raises(Uncertain) { provider(channel, journal).generate(inventory) }
        assert_equal 1, channel.requests.count { |item| item[:method] == "turn/start" }
        assert_equal(failure == :missing_terminal ? 1 : 0, channel.requests.count { |item| item[:method] == "turn/interrupt" })
        journal.close

        assert_includes File.read(path), '"event":"hold"'
        refute_includes File.read(path), '"event":"terminal"'
        journal = DurableTurnJournal.new(path)
        next_channel = Channel.new(path)
        assert_raises(Unavailable) { provider(next_channel, journal).generate(inventory) }
        assert_empty next_channel.requests
        journal.close
      end
    end
  end

  test "a clean terminal receipt is saved before another turn may be admitted" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path)
      assert_equal "Fixture", provider(channel, journal).generate(inventory).fetch("summary")
      events = File.readlines(path).map { |line| JSON.parse(line)["event"] }
      assert_equal %w[reviewed_start intent ack terminal], events
      assert journal.permit!
      journal.close
    end
  end

  test "a completed turn does not authorize any intent on a different server epoch after reopen" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path)
      assert_equal "Fixture", provider(channel, journal).generate(inventory).fetch("summary")
      journal.close

      journal = DurableTurnJournal.new(path)
      changed_channel = Channel.new(path)
      assert_raises(Unavailable) { provider(changed_channel, journal, epoch: EPOCH.merge("start_ticks" => 1200)).generate(inventory) }
      assert_empty changed_channel.requests.select { |item| %w[thread/start turn/start].include?(item[:method]) }
      assert_equal %w[reviewed_start intent ack terminal hold], File.readlines(path).map { |line| JSON.parse(line)["event"] }
      journal.close

      journal = DurableTurnJournal.new(path)
      original_channel = Channel.new(path)
      assert_raises(Unavailable) { provider(original_channel, journal).generate(inventory) }
      assert_empty original_channel.requests
      journal.close
    end
  end

  test "a reviewed header on another server epoch cannot open its first turn; invalid file and second process fail closed" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      assert_raises(Unavailable) { DurableTurnJournal.new(path) }
      assert_raises(Unavailable) { journal.start(epoch: EPOCH.merge("pid" => 11), thread: "fixture", digest: DIGEST) }
      journal.close
      File.open(path, "a") { |f| f.write('{"event":"intent"') }
      assert_raises(Unavailable) { DurableTurnJournal.new(path) }
    end
  end

  test "conflicting terminal identities cannot be cured by another completed event" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path, failure: :conflicting_terminal)
      assert_raises(Uncertain) { provider(channel, journal).generate(inventory) }
      assert_equal %w[reviewed_start intent ack hold], File.readlines(path).map { |line| JSON.parse(line)["event"] }
      journal.close
      journal = DurableTurnJournal.new(path)
      assert_raises(Unavailable) { journal.permit! }
      journal.close
    end
  end

  test "late protocol violations or transport loss prevent publication and durable completion" do
    [:late_callback, :slow_callback_rejection, :late_tool, :late_malformed_terminal, :late_conflicting_terminal, :late_disconnect].each do |failure|
      with_journal do |path|
        journal = DurableTurnJournal.new(path)
        channel = Channel.new(path, failure: failure)
        assert_raises(Uncertain, failure.to_s) { provider(channel, journal).generate(inventory) }
        assert_equal %w[reviewed_start intent ack hold], File.readlines(path).map { |line| JSON.parse(line)["event"] }, failure.to_s
        assert channel.requests.any? { |message| message[:id] == "callback" && message[:error] } if [:late_callback, :slow_callback_rejection].include?(failure)
        journal.close
        journal = DurableTurnJournal.new(path)
        assert_raises(Unavailable) { journal.permit! }
        journal.close
      end
    end
  end

  test "a separate thread's event does not contaminate our exact receipt" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path, failure: :unrelated_event)
      assert_equal "Fixture", provider(channel, journal).generate(inventory).fetch("summary")
      assert_equal %w[reviewed_start intent ack terminal], File.readlines(path).map { |line| JSON.parse(line)["event"] }
      journal.close
    end
  end

  test "a terminal event received after a failure is recorded without releasing the durable hold" do
    with_journal do |path|
      journal = DurableTurnJournal.new(path)
      channel = Channel.new(path, failure: :late_terminal)
      assert_raises(Uncertain) { provider(channel, journal).generate(inventory) }
      events = File.readlines(path).map { |line| JSON.parse(line) }
      assert_equal %w[reviewed_start intent ack hold terminal], events.map { |event| event["event"] }
      assert_equal "interrupted", events.last["status"]
      journal.close
      journal = DurableTurnJournal.new(path)
      assert_raises(Unavailable) { journal.permit! }
      journal.close
    end
  end

end
