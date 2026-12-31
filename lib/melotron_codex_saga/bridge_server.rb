require "socket"
require "timeout"
require "thread"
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
  class BridgeServer
    REQUEST_TIMEOUT = 5
    WRITE_TIMEOUT = 5
    CALL_TIMEOUT = 270
    MAX_CALLS_PER_HOUR = 20

    def initialize(path:, provider:, uid: Process.uid, journal: nil)
      @path = path
      @provider = provider
      @journal = journal
      @uid = uid
      @mutex = Mutex.new
      @active = false
      @blocked = false
      @attempts = []
    end

    def run
      validate_directory!
      lock_path = File.join(File.dirname(@path), ".bridge.lock")
      File.open(lock_path, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lock|
        raise Unavailable unless lock.stat.file? && private_owner?(lock.stat) && lock.flock(File::LOCK_EX | File::LOCK_NB)
        # Never unlink a pre-existing socket whose owner/liveness is unknown.
        raise Unavailable if File.exist?(@path) || File.symlink?(@path)

        previous_umask = File.umask(0o077)
        server = UNIXServer.new(@path)
        File.umask(previous_umask)
        previous_umask = nil
        identity = File.lstat(@path)
        File.chmod(0o600, @path)
        loop do
          client = server.accept
          if authorized?(client) && reserve
            Thread.new(client) do |connection|
              Thread.current.report_on_exception = false
              begin
                handle(connection)
              ensure
                connection.close
                @mutex.synchronize { @active = false }
              end
            end
          else
            write_error(client)
            client.close
          end
        end
      ensure
        File.umask(previous_umask) if previous_umask
        server&.close
        if identity && File.socket?(@path) && File.lstat(@path).ino == identity.ino
          File.unlink(@path)
        end
      end
    end

    # Public bounded request/response boundary, with the transport and provider
    # tested independently. The server admits at most one connection at a time.
    def handle(connection)
      envelope = Timeout.timeout(REQUEST_TIMEOUT, Unavailable) { Protocol.read_line(connection, Protocol::MAX_REQUEST) }
      raise Unavailable unless envelope.is_a?(Hash)
      if envelope["kind"] == "television_research_status"
        return television_status(connection,envelope)
      end
      contract = case envelope["kind"]
      when "saga_editorial" then Protocol
      when "section_design" then SectionProtocol
      when "work_design" then WorkProtocol
      when "catalog_descriptions" then ContextProtocol
      when "music_research" then MusicResearchProtocol
      when "screen_research" then ScreenResearchProtocol
      when "catalog_entity_research" then EntityResearchProtocol
      when "local_music_relations" then LocalMusicRelationsProtocol
      when "director_relations" then DirectorRelationsProtocol
      when "television_research" then TelevisionResearchProtocol
      else raise Unavailable
      end
      data = contract.inventory(envelope)
      if contract == SectionProtocol
        raise Unavailable unless @provider.respond_to?(:section_allowed?) && @provider.section_allowed?(data["surface"])
      elsif contract == WorkProtocol
        raise Unavailable unless @provider.respond_to?(:work_allowed?) && @provider.work_allowed?(data["reference"])
      elsif contract == ContextProtocol
        raise Unavailable unless @provider.respond_to?(:context_allowed?) && @provider.context_allowed?(data)
      elsif contract == MusicResearchProtocol
        raise Unavailable unless @provider.respond_to?(:research_allowed?) && @provider.research_allowed?(data)
      elsif contract == ScreenResearchProtocol
        raise Unavailable unless @provider.respond_to?(:screen_research_allowed?) && @provider.screen_research_allowed?(data)
      elsif contract == EntityResearchProtocol
        unless @provider.respond_to?(:entity_research_allowed?) && @provider.entity_research_allowed?(data)
          if DirectorResearchProtocol.reference?(data["reference"])
            raise EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
          end
          raise Unavailable
        end
      elsif contract == LocalMusicRelationsProtocol
        raise Unavailable unless @provider.respond_to?(:local_music_relations_allowed?) && @provider.local_music_relations_allowed?(data)
      elsif contract == TelevisionResearchProtocol
        unless @provider.respond_to?(:television_research_allowed?) && @provider.television_research_allowed?(data)
          raise EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
        end
      elsif contract == DirectorRelationsProtocol
        unless @provider.respond_to?(:director_relations_allowed?) && @provider.director_relations_allowed?(data)
          raise EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
        end
      end
      if @blocked || !journal_permits? || !admit_call?
        if contract == TelevisionResearchProtocol || contract == DirectorRelationsProtocol || contract == EntityResearchProtocol && DirectorResearchProtocol.reference?(data["reference"])
          raise EntityResearchFailure.new({ "turn_started" => false, "tokens" => nil }, uncertain: false)
        end
        raise Unavailable
      end

      result = Timeout.timeout(CALL_TIMEOUT, Uncertain) do
        if contract == SectionProtocol
          @provider.generate_section(data)
        elsif contract == WorkProtocol
          @provider.generate_work(data)
        elsif contract == ContextProtocol
          @provider.generate_context(data)
        elsif contract == MusicResearchProtocol
          @provider.generate_research(data)
        elsif contract == ScreenResearchProtocol
          @provider.generate_screen_research(data)
        elsif contract == EntityResearchProtocol
          @provider.generate_entity_research(data)
        elsif contract == LocalMusicRelationsProtocol
          @provider.generate_local_music_relations(data)
        elsif contract == DirectorRelationsProtocol
          @provider.generate_director_relations(data)
        elsif contract == TelevisionResearchProtocol
          @provider.generate_television_research(data)
        else
          @provider.generate(data)
        end
      end
      result = contract == TelevisionResearchProtocol ? contract.validate_receipt(data, result) : contract.validate_result(data, result)
      write_response(connection, "result" => result)
    rescue UnverifiedQuotaWindow
      # Fixed operator diagnostic; never log account details, percentages or inventory.
      warn "Melotron Codex: no inference; both quota windows must be known and below 80%."
      write_error(connection)
    rescue EntityResearchFailure => error
      block!("uncertain_turn") if error.uncertain
      cooldown = error.cooldown && { "group" => error.cooldown.group, "seconds" => error.cooldown.seconds }
      write_response(connection, "error" => "entity_research_failed", "attempt" => error.attempt,
        "uncertain" => error.uncertain, "cooldown" => cooldown)
    rescue ProviderCooldown => error
      block!("provider_cooldown")
      write_response(connection, "error" => "provider_cooldown", "group" => error.group, "seconds" => error.seconds)
    rescue Uncertain
      block!("uncertain_turn")
      write_error(connection)
    rescue Unavailable, IOError, SystemCallError, JSON::GeneratorError, TypeError
      write_error(connection)
    rescue StandardError
      # Never emit an exception containing untrusted inventory/response data to the journal.
      # Unexpected protocol failures require inspection before any additional turn.
      block!("unexpected_failure")
      write_error(connection)
    end

    private

    def television_status(connection,envelope)
      data = TelevisionResearchProtocol.status_inventory(envelope)
      ready = if @provider.respond_to?(:television_research_ready_countries) && !@blocked && journal_permits? && capacity_available?
        Timeout.timeout(4, Unavailable) { @provider.television_research_ready_countries(data) }
      else
        []
      end
      result = {"version"=>TelevisionResearchProtocol::VERSION,"ready_countries"=>ready}
      TelevisionResearchProtocol.validate_status(data, result)
      write_response(connection, "result"=>result)
    rescue StandardError
      # A read-only advisory failure never becomes a durable generation hold.
      begin
        write_error(connection)
      rescue StandardError
        nil
      end
    end

    def capacity_available?
      @mutex.synchronize do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @attempts.count { |attempt| now - attempt < 3600 } < MAX_CALLS_PER_HOUR
      end
    end

    def journal_permits?
      !@journal || @journal.permit!
    rescue Unavailable
      false
    end

    def block!(reason)
      @mutex.synchronize { @blocked = true }
      @journal&.hold!(reason)
    rescue Unavailable
      nil
    end

    def reserve
      @mutex.synchronize do
        return false if @active || @blocked || !journal_permits?
        @active = true
      end
    end

    def admit_call?
      @mutex.synchronize do
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        @attempts.reject! { |attempt| now - attempt >= 3600 }
        return false if @attempts.size >= MAX_CALLS_PER_HOUR
        @attempts << now
        true
      end
    end

    def authorized?(connection)
      _, uid, = connection.getsockopt(Socket::SOL_SOCKET, Socket::SO_PEERCRED).data.unpack("iii")
      uid == @uid
    rescue SystemCallError, IOError, NameError
      false
    end

    def validate_directory!
      raise Unavailable unless @path.is_a?(String) && @path.start_with?("/")
      directory = File.lstat(File.dirname(@path))
      raise Unavailable unless directory.directory? && private_owner?(directory)
    rescue SystemCallError
      raise Unavailable
    end

    def private_owner?(stat)
      stat.uid == @uid && (stat.mode & 0o077).zero?
    end

    def write_error(connection)
      write_response(connection, "error" => "unavailable")
    rescue Unavailable, IOError, SystemCallError
      nil
    end

    def write_response(connection, response)
      payload = JSON.generate(response) + "\n"
      raise Unavailable if payload.bytesize > Protocol::MAX_RESPONSE
      Timeout.timeout(WRITE_TIMEOUT, Unavailable) { connection.write(payload) }
    end
  end
end
