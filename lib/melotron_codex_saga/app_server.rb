require "socket"
require "digest"
require_relative "durable_turn_journal"
require "timeout"
require "websocket/driver"
require_relative "protocol"
require_relative "section_protocol"
require_relative "work_protocol"
require_relative "context_protocol"
require_relative "music_research_protocol"
require_relative "screen_research_protocol"
require_relative "entity_research_protocol"
require_relative "local_music_relations_protocol"
require_relative "director_relations_protocol"
require_relative "television_research_protocol"

module MelotronCodexSaga
  class AppServerChannel
    SOCKET = File.expand_path("~/.codex/app-server-control/app-server-control.sock")
    MAX_FRAME = 1024 * 1024
    MAX_PENDING = 64

    def initialize(path: SOCKET)
      @messages = []
      @open = false
      Timeout.timeout(10, Unavailable) do
        @socket = UNIXSocket.new(path)
        @driver = WebSocket::Driver.client(self, max_length: MAX_FRAME)
        @driver.on(:open) { @open = true }
        @driver.on(:message) do |event|
          raise Unavailable if @messages.size >= MAX_PENDING
          message = JSON.parse(event.data)
          raise Unavailable unless message.is_a?(Hash)
          @messages << message
        end
        @driver.on(:error) { raise Unavailable }
        @driver.on(:close) { @open = false }
        @driver.start
        read until @open
      end
    rescue Unavailable, SystemCallError, IOError, JSON::ParserError
      close
      raise Unavailable
    end

    def url = "ws://localhost/rpc"
    def write(data) = @socket.write(data)

    def send_message(message)
      raise Unavailable unless @open && @driver.text(JSON.generate(message))
    end

    def receive
      read while @messages.empty? && @open
      @messages.shift || raise(Unavailable)
    end

    def close
      @socket&.close unless @socket&.closed?
    end

    private

    def read
      @driver.parse(@socket.readpartial(16_384))
    end
  end

  class AppServerClient
    TEXT_ITEMS = %w[userMessage agentMessage reasoning].freeze
    TOKEN_EVENT = "thread/tokenUsage/updated"
    class UsageWindowElapsed < StandardError; end
    attr_reader :token_usage, :terminal_status
    TEXT_EVENTS = %w[item/agentMessage/delta item/reasoning/summaryTextDelta item/reasoning/textDelta item/reasoning/summaryPartAdded].freeze
    REJECTION = { code: -32601, message: "This editorial bridge does not permit agent requests." }.freeze

    def initialize(channel, request_timeout: 15, turn_timeout: 240)
      @channel = channel
      @request_timeout = request_timeout
      @turn_timeout = turn_timeout
      @id = 0
      @events = []
      request("initialize", clientInfo: { name: "melotron-saga", version: "1.0" }, capabilities: { experimentalApi: true })
      @channel.send_message(method: "initialized")
    end

    def request(method, params = {})
      @id += 1
      Timeout.timeout(@request_timeout, Unavailable) do
        @channel.send_message(id: @id, method: method, params: params)
        loop do
          message = receive
          return message.fetch("result") if message["id"] == @id && message.key?("result")
          raise Unavailable if message["id"] == @id && message.key?("error")

          if own_event?(message)
            raise Unavailable if @events.size >= 64
            @events << message
          end
        end
      end
    rescue IOError, SystemCallError, JSON::ParserError, KeyError, TypeError
      raise Unavailable
    end

    def observe(thread)
      @thread = thread
      @events.clear
      @token_usage = nil
      @terminal_status = nil
      @terminal_conflict = false
    end

    def result(turn)
      text = nil
      Timeout.timeout(@turn_timeout, Unavailable) do
        loop do
          message = @events.shift || receive
          next unless own_event?(message)

          params = message.fetch("params")
          if message["method"] == "turn/completed"
            unless observe_terminal(message, turn)
              raise Unavailable if @terminal_conflict
              next
            end
            raise Unavailable unless @terminal_status == "completed" && text
            return JSON.parse(text)
          end
          next unless (params["turnId"] || params.dig("turn", "id")) == turn
          if message["method"] == TOKEN_EVENT
            observe_usage(message, turn)
            next
          end

          next if TEXT_EVENTS.include?(message["method"])
          raise Unavailable unless %w[item/started item/completed].include?(message["method"])
          item = params.fetch("item")
          raise Unavailable unless recognized_item?(item)
          next unless message["method"] == "item/completed"
          if item["type"] == "agentMessage" && [nil, "final_answer", "finalAnswer"].include?(item["phase"])
            text = item.fetch("text")
            raise Unavailable unless text.is_a?(String) && text.bytesize <= Protocol::MAX_RESPONSE
          end
        end
      end
    rescue IOError, SystemCallError, JSON::ParserError, KeyError, TypeError
      raise Unavailable
    end

    # A final counter notification can arrive just after turn/completed.
    # Reading a bounded extra window is not another turn or provider request.
    def collect_usage(turn)
      return @token_usage unless @thread && turn
      @events.each { |message| observe_late_event(message, turn) }
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 0.5
      loop do
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise UsageWindowElapsed unless remaining.positive?
        message = Timeout.timeout(remaining, UsageWindowElapsed) { receive }
        observe_late_event(message, turn)
      end
    rescue UsageWindowElapsed
      @token_usage
    rescue Unavailable, IOError, SystemCallError, Timeout::Error, JSON::ParserError, KeyError, TypeError
      # A protocol/transport failure is not the normal end of the window.
      # It invalidates our receipt even when completion was already observed.
      invalidate_terminal!
      @token_usage
    end

    def interrupt(thread, turn)
      Timeout.timeout(3, Unavailable) { request("turn/interrupt", threadId: thread, turnId: turn) }
    rescue Unavailable, IOError, SystemCallError, Timeout::Error
      nil
    end

    private

    def recognized_item?(item) = TEXT_ITEMS.include?(item["type"])

    def receive
      @channel.receive.tap do |message|
        if message.key?("id") && message.key?("method")
          # No callbacks, approvals, tool calls or other requests are permitted.
          reject_callback!(message)
        end
      end
    end

    def reject_callback!(message)
      # Rejection writes may block and exhaust the usage window. Preserve the
      # violation before doing any transport I/O.
      invalidate_terminal!
      @channel.send_message(id: message["id"], error: REJECTION)
      raise Unavailable
    end

    def own_event?(message)
      @thread && message.dig("params", "threadId") == @thread &&
        (message["method"] == TOKEN_EVENT || message["method"] == "turn/completed" || message["method"].to_s.start_with?("item/"))
    end

    def observe_late_event(message, turn)
      params = message["params"]
      return unless params.is_a?(Hash) && params["threadId"] == @thread

      case message["method"]
      when "turn/completed"
        observe_terminal(message, turn)
      when TOKEN_EVENT
        observe_usage(message, turn)
      else
        return unless message["method"].to_s.start_with?("item/")
        raise Unavailable unless receipt_identifier?(params["turnId"])
        return unless params["turnId"] == turn
        return if TEXT_EVENTS.include?(message["method"])
        item = params["item"]
        raise Unavailable unless %w[item/started item/completed].include?(message["method"]) &&
          item.is_a?(Hash) && TEXT_ITEMS.include?(item["type"])
      end
    end

    def invalidate_terminal!
      @terminal_conflict = true
      @terminal_status = nil
    end

    def observe_terminal(message, turn)
      return false unless message["method"] == "turn/completed" && message.dig("params", "threadId") == @thread
      params = message.fetch("params")
      terminal = params["turn"]
      explicit = params["turnId"]
      unless terminal.is_a?(Hash) && receipt_identifier?(terminal["id"]) &&
          (!params.key?("turnId") || receipt_identifier?(explicit))
        invalidate_terminal!
        return false
      end
      nested = terminal["id"]
      return false unless explicit == turn || nested == turn

      status = terminal["status"]
      if nested != turn || (explicit && explicit != turn) || !DurableTurnJournal::TERMINAL.include?(status) ||
          (@terminal_status && @terminal_status != status)
        invalidate_terminal!
      end
      return false if @terminal_conflict
      @terminal_status = status
      true
    end

    def receipt_identifier?(value)
      value.is_a?(String) && value.match?(DurableTurnJournal::IDENTIFIER)
    end

    def observe_usage(message, turn)
      return unless message["method"] == TOKEN_EVENT && message.dig("params", "threadId") == @thread &&
        message.dig("params", "turnId") == turn
      counters = EntityResearchTelemetry.counters(message.dig("params", "tokenUsage", "total"))
      @token_usage = counters if counters
    rescue TypeError, NoMethodError
      nil
    end
  end

  # A dedicated client for research only. The existing editorial clients
  # still reject every callback and every non-text item.
  class PublicResearchClient < AppServerClient
    def initialize(channel, research:)
      @research = research
      @call_ids = []
      @tool_names = research.tools.map { |tool| tool.fetch(:name) }.freeze
      super(channel)
    end

    def result(turn)
      @research_turn = turn
      super
    ensure
      @research_turn = nil
    end

    private

    def recognized_item?(item)
      super || (item["type"] == "dynamicToolCall" && item["namespace"].nil? &&
        @tool_names.include?(item["tool"]))
    end

    def receive
      loop do
        message = @channel.receive
        return message unless message.key?("id") && message.key?("method")

        params = message["params"]
        unless message["method"] == "item/tool/call" && params.is_a?(Hash) &&
          @thread && @research_turn && params["threadId"] == @thread && params["turnId"] == @research_turn &&
          params["namespace"].nil? && params["callId"].is_a?(String) && params["callId"].bytesize.between?(1, 256) &&
          !@call_ids.include?(params["callId"]) && @call_ids.size < @research.max_calls &&
          @tool_names.include?(params["tool"])
          reject_callback!(message)
        end
        @call_ids << params.fetch("callId")
        begin
          data = @research.call(params.fetch("tool"), params.fetch("arguments"))
          text = JSON.generate(data)
          raise Unavailable if text.bytesize > 16 * 1024
          @channel.send_message(id: message["id"], result: { success: true,
            contentItems: [{ type: "inputText", text: text }] })
        rescue ProviderCooldown
          @channel.send_message(id: message["id"], error: REJECTION)
          raise
        rescue Unavailable, KeyError, JSON::GeneratorError, TypeError
          @channel.send_message(id: message["id"], error: REJECTION)
          raise Unavailable
        end
      end
    end
  end

  class IncludedQuota
    LIMIT = 80

    def initialize(account:, verified:, allow_reported_null_secondary: false)
      @account = account.to_s
      @verified = verified
      @allow_reported_null_secondary = allow_reported_null_secondary == true
    end

    def verify!(client)
      raise Unavailable unless @verified && !@account.empty?
      account = client.request("account/read", refreshToken: false)
      raise Unavailable unless account.dig("account", "type") == "chatgpt"
      result = client.request("account/rateLimits/read")
      limits = result["rateLimits"]
      raise Unavailable unless result["accountId"] == @account && result["ordinaryUsageAllowed"] == true &&
        limits.is_a?(Hash) && limits["spendControlReached"] == false && limits.key?("rateLimitReachedType") && limits["rateLimitReachedType"].nil? &&
        zero_credits?(limits["credits"])
      # Codex reports both windows as nullable; absence is not a percentage
      # and cannot prove the user's conservative included-usage cap.
      # Only the separately authorized entity policy may accept the server's
      # explicit null. An absent key, malformed value, primary unknown or
      # known high secondary are never a permitted observation.
      secondary_valid = limits.key?("secondary") &&
        (window?(limits["secondary"]) || (@allow_reported_null_secondary && limits["secondary"].nil?))
      raise UnverifiedQuotaWindow unless window?(limits["primary"]) && secondary_valid
    end

    private

    def zero_credits?(credits)
      credits.is_a?(Hash) && credits["hasCredits"] == false && credits["unlimited"] == false &&
        Float(credits["balance"], exception: false) == 0
    end

    def window?(window)
      window.is_a?(Hash) && window["usedPercent"].is_a?(Numeric) && window["usedPercent"].between?(0, LIMIT - 1)
    end
  end

  class AppServer
    MODEL = "gpt-6-luna"
    EFFORT = "low"

    def initialize(quota:, section_enabled: false, section_surfaces: [], work_enabled: false, work_pilot: [], context_enabled: false, context_pilot: [], research_enabled: false, research_pilot: [], entity_research_enabled: false, entity_research_quota: nil, local_music_relations_enabled: false, local_music_relations_pilot: [], director_relations_enabled: false, director_relations_pilot: [], director_research_pilot: [], director_research_sources_factory: -> { DirectorResearchSources.new }, research_sources_factory: -> { MusicResearchSources.new }, screen_research_enabled: false, screen_research_pilot: [], screen_research_sources_factory: -> { ScreenResearchSources.new }, television_research_enabled: false, television_research_countries: [], television_research_sources_factory: -> { TelevisionResearchSources.new }, journal: nil, epoch_resolver: ->(client) { ServerEpoch.read(client) }, channel_factory: nil, client_factory: ->(channel) { AppServerClient.new(channel) })
      @quota = quota
      @section_enabled = section_enabled
      @section_surfaces = SectionProtocol.pilot_surfaces(section_surfaces)
      @work_enabled = work_enabled
      @work_pilot = WorkProtocol.pilot_references(work_pilot)
      @context_enabled = context_enabled
      @context_pilot = ContextProtocol.pilot_references(context_pilot)
      @research_enabled = research_enabled
      @entity_research_enabled = entity_research_enabled
      @local_music_relations_enabled = local_music_relations_enabled
      @local_music_relations_pilot = LocalMusicRelationsProtocol.pilot_references(local_music_relations_pilot)
      @director_relations_enabled = director_relations_enabled
      @director_relations_pilot = DirectorRelationsProtocol.pilot_references(director_relations_pilot)
      @director_research_pilot = director_research_pilot.select { |reference| DirectorResearchProtocol.reference?(reference) }.first(3)
      @director_research_sources_factory = director_research_sources_factory
      @entity_research_quota = entity_research_quota || quota
      @research_pilot = MusicResearchProtocol.pilot_ids(research_pilot)
      @research_sources_factory = research_sources_factory
      @screen_research_enabled = screen_research_enabled
      @screen_research_pilot = ScreenResearchProtocol.pilot_ids(screen_research_pilot)
      @screen_research_sources_factory = screen_research_sources_factory
      @television_research_enabled = television_research_enabled
      @television_research_countries = TelevisionResearchProtocol.countries(television_research_countries)
      @television_research_sources_factory = television_research_sources_factory
      @journal = journal
      @epoch_resolver = epoch_resolver
      @production_channel = channel_factory.nil?
      @channel_factory = channel_factory || -> { AppServerChannel.new }
      @client_factory = client_factory
    end

    def generate(data)
      generate_request(data, model: MODEL, effort: EFFORT, contract: Protocol)
    end

    def section_allowed?(surface)
      @section_enabled && @section_surfaces.include?(surface)
    end

    def generate_section(data)
      SectionProtocol.request(data)
      raise Unavailable unless section_allowed?(data["surface"])
      generate_request(data, model: SectionProtocol::MODEL, effort: SectionProtocol::EFFORT, contract: SectionProtocol)
    end

    def work_allowed?(reference)
      @work_enabled && @work_pilot.include?(reference)
    end

    def generate_work(data)
      raise Unavailable unless WorkProtocol.valid_data?(data) && work_allowed?(data["reference"])

      WorkProtocol.request(reference: data["reference"], locale: data["locale"], inventory: data["inventory"])
      generate_request(data, model: WorkProtocol::MODEL, effort: WorkProtocol::EFFORT, contract: WorkProtocol)
    end

    def context_allowed?(data)
      @context_enabled && ContextProtocol.authorized?(data, @context_pilot)
    end

    def generate_context(data)
      ContextProtocol.request(reference: data["reference"], inventory: data["inventory"])
      raise Unavailable unless context_allowed?(data)

      generate_request(data, model: MODEL, effort: EFFORT, contract: ContextProtocol)
    end

    def research_allowed?(data)
      MusicResearchProtocol.uuid?(data["artist_id"]) && @research_enabled && @research_pilot.include?(data["artist_id"])
    end

    def generate_research(data)
      MusicResearchProtocol.request(artist_id: data["artist_id"])
      raise Unavailable unless research_allowed?(data)
      research = MusicResearch.new(data.fetch("artist_id"), sources: @research_sources_factory.call)
      generate_request(data, model: MusicResearchProtocol::MODEL, effort: MusicResearchProtocol::EFFORT,
        contract: MusicResearchProtocol, research: research)
    end

    def screen_research_allowed?(data)
      ScreenResearchProtocol.reference?(data["reference"]) && @screen_research_enabled && @screen_research_pilot.include?(data["reference"])
    end

    def generate_screen_research(data)
      ScreenResearchProtocol.request(reference: data["reference"], wikidata_qid: data["wikidata_qid"])
      raise Unavailable unless screen_research_allowed?(data)
      research = ScreenResearch.new(data.fetch("reference"), sources: @screen_research_sources_factory.call, wikidata_qid: data["wikidata_qid"])
      generate_request(data, model: ScreenResearchProtocol::MODEL, effort: ScreenResearchProtocol::EFFORT,
        contract: ScreenResearchProtocol, research: research)
    end

    def entity_research_allowed?(data)
      return false unless @entity_research_enabled
      return false unless data.is_a?(Hash)
      return false if DirectorResearchProtocol.reference?(data["reference"]) && !@director_research_pilot.include?(data["reference"])
      envelope = EntityResearchProtocol.request(reference: data["reference"], artist_id: data["artist_id"], wikidata_qid: data["wikidata_qid"])
      EntityResearchProtocol.inventory(envelope) == data
    rescue Unavailable
      false
    end

    def local_music_relations_allowed?(data)
      @local_music_relations_enabled && @local_music_relations_pilot.include?(data.dig("seed","ref"))
    end

    def generate_local_music_relations(data)
      raise Unavailable unless local_music_relations_allowed?(data)
      contract=LocalMusicRelationsProtocol
      generate_request(data,model:contract::MODEL,effort:contract::EFFORT,contract:contract)
    end

    def director_relations_allowed?(data)
      @director_relations_enabled && @director_relations_pilot.include?(DirectorRelationsProtocol.reference(data["director"]))
    end

    def generate_director_relations(data)
      attempt = { "turn_started" => false, "tokens" => nil }
      raise Unavailable unless director_relations_allowed?(data)

      contract = DirectorRelationsProtocol
      contract.validate_inventory(data)
      generate_request(data, model: contract::MODEL, effort: contract::EFFORT, contract: contract, attempt: attempt)
    rescue Unavailable => error
      raise EntityResearchFailure.new(attempt, uncertain: error.is_a?(Uncertain))
    end

    def television_research_allowed?(data)
      @television_research_enabled && Protocol.exact_keys?(data, %w[country cursor known observed]) &&
        @television_research_countries.include?(data["country"])
    end

    def television_research_ready_countries(data)
      allowed = data.fetch("countries").select { |country| television_research_allowed?({"country"=>country,"cursor"=>nil,"known"=>[],"observed"=>nil}) }
      return [] if allowed.empty? || !@journal
      @journal.permit!
      channel = @channel_factory.call
      client = @client_factory.call(channel)
      @quota.verify!(client)
      @journal.reviewed_epoch?(@epoch_resolver.call(client)) ? allowed : []
    rescue Unavailable, Timeout::Error, SystemCallError, IOError
      []
    ensure
      channel&.close
    end

    def generate_television_research(data)
      attempt = { "turn_started" => false, "tokens" => nil }
      raise Unavailable unless television_research_allowed?(data)
      research = TelevisionResearch.new(data, sources: @television_research_sources_factory.call)
      contract = TelevisionResearchProtocol
      result = generate_request(data, model: contract::MODEL, effort: contract::EFFORT, contract: contract,
        research: research, quota: @quota, attempt: attempt, before_turn: -> { research.prepare })
      contract.validate_receipt(data, { "publication" => result, "attempt" => attempt })
    rescue Unavailable => error
      raise EntityResearchFailure.new(attempt, uncertain: attempt["turn_started"] && error.is_a?(Uncertain),
        cooldown: (error if error.is_a?(ProviderCooldown)))
    end

    def generate_entity_research(data)
      attempt = { "turn_started" => false, "tokens" => nil }
      raise Unavailable unless entity_research_allowed?(data)
      contract, input = EntityResearchProtocol.contract_data(data)
      research = if contract == MusicResearchProtocol
        MusicResearch.new(input.fetch("artist_id"), sources: @research_sources_factory.call)
      elsif contract == DirectorResearchProtocol
        DirectorResearch.new(input.fetch("reference"), sources: @director_research_sources_factory.call)
      else
        ScreenResearch.new(input.fetch("reference"), sources: @screen_research_sources_factory.call, wikidata_qid: input["wikidata_qid"])
      end
      result = generate_request(input, model: contract::MODEL, effort: contract::EFFORT,
        contract: contract, research: research, quota: (contract == DirectorResearchProtocol ? @quota : @entity_research_quota), attempt: attempt)
      EntityResearchProtocol.validate_result(data, { "publication" => result, "attempt" => attempt })
    rescue Unavailable => error
      raise EntityResearchFailure.new(attempt, uncertain: error.is_a?(Uncertain),
        cooldown: (error if error.is_a?(ProviderCooldown)))
    end

    private

    def generate_request(data, model:, effort:, contract:, research: nil, quota: @quota, attempt: nil, before_turn: nil)
      raise Unavailable if @production_channel && !@journal
      @journal&.permit!
      channel = @channel_factory.call
      client = research ? PublicResearchClient.new(channel, research: research) : @client_factory.call(channel)
      quota.verify!(client)
      if @journal
        epoch = @epoch_resolver.call(client)
        @journal.verify_epoch!(epoch)
      end
      if before_turn
        publication = before_turn.call
        return contract.validate_result(data, publication) if publication
        # Metadata preparation can take time; reverify immediately before
        # opening the billable path rather than using the earlier snapshot.
        quota.verify!(client)
        @journal.verify_epoch!(@epoch_resolver.call(client)) if @journal
      end
      response = client.request("thread/start", ephemeral: true, isolatedDynamicTools: true, dynamicTools: (research ? research.tools : []), environments: [],
        baseInstructions: (research ? contract::SECURITY : Protocol::SECURITY), developerInstructions: "Devolvé únicamente el JSON solicitado.",
        model: model, modelProvider: "openai", approvalPolicy: "never", sandbox: "read-only", allowProviderModelFallback: false)
      raise Unavailable unless isolated?(response, model)
      thread = response.fetch("thread").fetch("id")
      raise Unavailable unless valid_id?(thread)
      client.observe(thread)

      # Seal the exact intention before the first potentially billable message.
      params = { threadId: thread, input: [{ type: "text", text: contract.prompt(data), text_elements: [] }],
        effort: effort, serviceTier: "default", environments: [], outputSchema: (contract.respond_to?(:schema_for) ? contract.schema_for(data) : contract::SCHEMA) }
      intent = @journal&.start(epoch: epoch, thread: thread, digest: Digest::SHA256.hexdigest(JSON.generate(params)))
      started = true
      attempt["turn_started"] = true if attempt
      reply = client.request("turn/start", params)
      turn = reply.fetch("turn").fetch("id")
      raise Unavailable unless valid_id?(turn)
      @journal&.acknowledge(intent, turn: turn)
      acknowledged = true
      raise Unavailable unless no_environment?(reply) && no_environment?(reply.fetch("turn"))
      result = client.result(turn)
      if @journal
        usage = client.collect_usage(turn)
        usage_collected = true
        @journal.terminal(intent, turn: turn, status: client.terminal_status)
      end
      started = false
      contract.validate_result(data, research ? research.publish(result) : result)
    rescue UnverifiedQuotaWindow
      raise
    rescue ProviderCooldown
      if started && valid_id?(thread) && valid_id?(turn) && (!@journal || !client.terminal_status)
        client.interrupt(thread, turn)
      end
      if @journal
        persist_hold("provider_cooldown")
      end
      raise
    rescue Unavailable, Timeout::Error, SystemCallError, IOError, KeyError, TypeError, JSON::ParserError
      if started
        client.interrupt(thread, turn) if valid_id?(thread) && valid_id?(turn) && (!@journal || !client.terminal_status)
        persist_hold("uncertain_turn") if @journal
        raise Uncertain
      end
      raise Unavailable
    ensure
      begin
        if client && valid_id?(turn) && (attempt || @journal)
          usage = client.collect_usage(turn) unless usage_collected
          attempt["tokens"] = usage if attempt
          # An exact late receipt is evidence, never authorization to release a hold.
          if @journal && started && intent && acknowledged && client.terminal_status
            @journal.terminal(intent, turn: turn, status: client.terminal_status)
          end
        end
      rescue Unavailable
        persist_hold("uncertain_turn") if @journal && started
      ensure
        channel&.close
      end
    end

    def persist_hold(reason)
      @journal.hold!(reason)
    rescue Unavailable
      # Any incomplete intent or failed write remains non-admissible.
      nil
    end

    def valid_id?(value)
      value.is_a?(String) && !value.empty? && value.bytesize <= 256
    end

    def isolated?(response, model)
      response["isolatedDynamicTools"] == true && response.dig("thread", "ephemeral") == true &&
        response["model"] == model && response["modelProvider"] == "openai" && response["approvalPolicy"] == "never" &&
        response.dig("sandbox", "type") == "readOnly" && response.dig("sandbox", "networkAccess") == false &&
        no_environment?(response) && no_environment?(response.fetch("thread"))
    end

    def no_environment?(response)
      !response.key?("environments") || response["environments"] == []
    end
  end
end
