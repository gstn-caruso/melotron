require "securerandom"
require_relative "protocol"

module MelotronCodexSaga
  # The control socket identifies the server's process; PID alone can be recycled.
  class ServerEpoch
    def self.read(client)
      pid = client.request("server/diagnostics").dig("process", "id")
      raise Unavailable unless pid.is_a?(Integer) && pid.positive?
      stat = File.read("/proc/#{pid}/stat", 4096)
      ticks = Integer(stat.rpartition(") ").last.split.fetch(19), exception: false)
      epoch = { "pid" => pid, "boot_id" => File.read("/proc/sys/kernel/random/boot_id", 80).strip, "start_ticks" => ticks }
      raise Unavailable unless valid?(epoch)
      epoch
    rescue SystemCallError, IOError, KeyError, IndexError, NoMethodError
      raise Unavailable
    end

    def self.valid?(epoch)
      epoch.is_a?(Hash) && epoch.keys.sort == %w[boot_id pid start_ticks] &&
        epoch["pid"].is_a?(Integer) && epoch["pid"].positive? &&
        epoch["start_ticks"].is_a?(Integer) && epoch["start_ticks"].positive? &&
        epoch["boot_id"].is_a?(String) && epoch["boot_id"].match?(/\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/)
    end
  end

  # Two local observations are not a terminal receipt. In particular, this
  # cannot prove that other clients of the shared daemon stopped admissions.
  # The reviewed_start record requires that explicit operator attestation.
  module RecoveryEvidence
    module_function

    def valid?(observations, admissions_paused_attested:)
      return false unless admissions_paused_attested == true && observations.is_a?(Array) && observations.size == 2
      return false unless observations.all? do |item|
        item.is_a?(Hash) && item.keys.sort == %w[active_turns epoch in_flight_requests observed_at pending_requests queued_requests] &&
          ServerEpoch.valid?(item["epoch"]) && %w[active_turns pending_requests queued_requests].all? { |key| item[key] == 0 } &&
          item["in_flight_requests"] == 1 && item["observed_at"].is_a?(String)
      end
      observations.first["epoch"] == observations.last["epoch"] &&
        (Time.iso8601(observations.last["observed_at"]) - Time.iso8601(observations.first["observed_at"])).between?(2, 30)
    rescue ArgumentError
      false
    end
  end

  # Private host-owned append-only evidence. No provision/reset RPC, no
  # creation of a missing file, and no interpretation of timeout as terminal.
  # One bridge holds the lock for its lifetime, including during provider calls.
  class DurableTurnJournal
    MAX_BYTES = 16 * 1024 * 1024
    TERMINAL = %w[completed interrupted failed].freeze
    IDENTIFIER = /\A[[:alnum:]_-]{1,256}\z/
    NONCE = /\A[0-9a-f]{32}\z/
    DIGEST = /\A[0-9a-f]{64}\z/
    HOLD_REASONS = %w[uncertain_turn provider_cooldown operator_review unexpected_failure].freeze

    def initialize(path, uid: Process.uid)
      raise Unavailable unless path.is_a?(String) && path.start_with?("/")
      directory = File.lstat(File.dirname(path))
      raise Unavailable unless directory.directory? && directory.uid == uid && (directory.mode & 0o077).zero?
      @file = File.open(path, File::RDWR | File::APPEND | File::NOFOLLOW)
      stat = @file.stat
      raise Unavailable unless stat.file? && stat.nlink == 1 && stat.uid == uid && (stat.mode & 0o077).zero?
      raise Unavailable unless @file.flock(File::LOCK_EX | File::LOCK_NB) && stat.size.between?(1, MAX_BYTES)
      @pending = nil
      @held = false
      @failed = false
      @seen = {}
      read!
    rescue Unavailable, SystemCallError, IOError, JSON::ParserError, TypeError
      close
      raise Unavailable
    end

    def permit!
      raise Unavailable if @failed || @held || @pending || @file.nil? || @file.closed?
      true
    end

    def reviewed_epoch?(epoch)
      permit! && epoch == @reviewed_epoch
    rescue Unavailable
      false
    end

    def verify_epoch!(epoch)
      permit!
      return true if epoch == @reviewed_epoch

      hold!("operator_review")
      raise Unavailable
    end

    def start(epoch:, thread:, digest:)
      verify_epoch!(epoch)
      id = SecureRandom.hex(16)
      append!( "event" => "intent", "id" => id, "epoch" => epoch, "thread" => thread, "digest" => digest )
      id
    end

    def acknowledge(id, turn:)
      append!( "event" => "ack", "id" => id, "turn" => turn )
    end

    def terminal(id, turn:, status:)
      append!( "event" => "terminal", "id" => id, "turn" => turn, "status" => status )
    end

    def hold!(reason)
      return if @held
      append!( "event" => "hold", "reason" => reason )
    end

    def close
      @file&.close unless @file&.closed?
    end

    private

    def read!
      @file.rewind
      first = @file.gets
      raise Unavailable unless first&.end_with?("\n")
      header = JSON.parse(first)
      history = header.is_a?(Hash) ? header["historical"] : nil
      raise Unavailable unless header.is_a?(Hash) && header.keys.sort == %w[admissions_paused_attested event historical observations version] &&
        header["event"] == "reviewed_start" && header["version"] == 1 &&
        (history.nil? || (history.is_a?(Hash) && history.keys.sort == %w[attempt_id outcome] &&
          history["attempt_id"].is_a?(Integer) && history["attempt_id"].positive? && history["outcome"] == "indeterminate")) &&
        RecoveryEvidence.valid?(header["observations"], admissions_paused_attested: header["admissions_paused_attested"])
      @reviewed_epoch = header["observations"].last.fetch("epoch")
      @file.each_line do |line|
        raise Unavailable unless line.end_with?("\n")
        apply!(JSON.parse(line))
      end
    end

    def append!(record)
      raise Unavailable if @failed || @file.nil? || @file.closed?
      record = record.merge("at" => Time.now.utc.iso8601(6))
      # Apply first; if writing fails, never continue with this process.
      apply!(record)
      text = JSON.generate(record) + "\n"
      raise IOError if @file.size + text.bytesize > MAX_BYTES
      raise IOError unless @file.write(text) == text.bytesize
      @file.flush
      @file.fsync
      true
    rescue SystemCallError, IOError, JSON::GeneratorError
      @failed = true
      raise Unavailable
    end

    def apply!(record)
      raise Unavailable unless record.is_a?(Hash) && record["at"].is_a?(String)
      Time.iso8601(record["at"])
      case record["event"]
      when "intent"
        raise Unavailable unless record.keys.sort == %w[at digest epoch event id thread] &&
          !@pending && !@held && !@seen.key?(record["id"]) &&
          record["epoch"] == @reviewed_epoch &&
          matching?(record["id"], NONCE) && matching?(record["thread"], IDENTIFIER) &&
          matching?(record["digest"], DIGEST) && ServerEpoch.valid?(record["epoch"])
        @seen[record["id"]] = true
        @pending = record
      when "ack"
        raise Unavailable unless record.keys.sort == %w[at event id turn] &&
          @pending && @pending["id"] == record["id"] && !@pending.key?("turn") && matching?(record["turn"], IDENTIFIER)
        @pending = @pending.merge("turn" => record["turn"])
      when "terminal"
        raise Unavailable unless record.keys.sort == %w[at event id status turn] &&
          @pending && @pending["id"] == record["id"] && @pending["turn"] == record["turn"] &&
          @pending.key?("turn") && TERMINAL.include?(record["status"])
        @pending = nil
      when "hold"
        raise Unavailable unless record.keys.sort == %w[at event reason] && !@held && HOLD_REASONS.include?(record["reason"])
        @held = true
      else
        raise Unavailable
      end
    rescue ArgumentError
      raise Unavailable
    end

    def matching?(value, pattern)
      value.is_a?(String) && value.match?(pattern)
    end
  end
end
