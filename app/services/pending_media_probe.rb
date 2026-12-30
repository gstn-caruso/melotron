require "fileutils"
require "json"
require "tempfile"

# A failed or unsupported file cannot monopolize the next periodic batch.
# Advance through exact pending revisions; after a sweep, retry old failures
# no sooner than an hour. Newly imported higher IDs can still be considered.
class PendingMediaProbe
  BATCH_SIZE = 10
  RETRY_INTERVAL = 1.hour

  def initialize(source, probe: MediaProbe.new(source),
    state_path: Rails.root.join("storage", "library-observations", "#{source.key}.probe.json"))
    @probe, @state_path = probe, Pathname(state_path)
  end

  def call
    cursor, retry_after = state
    pending = @probe.pending_items
    entries = pending.where("media_items.id > ?", cursor).order(:id).limit(BATCH_SIZE).to_a
    now = Time.current.to_i
    if entries.empty? && cursor.positive?
      if retry_after.zero?
        retry_after = now + RETRY_INTERVAL.to_i
      elsif now >= retry_after
        cursor = retry_after = 0
        entries = pending.order(:id).limit(BATCH_SIZE).to_a
      end
    end
    probed = entries.count { |entry| @probe.read(entry) }
    save(entries.last&.id || cursor, retry_after)
    probed
  end

  private

  def state
    parsed = JSON.parse(@state_path.read)
    if parsed.is_a?(Array) && parsed.size == 2 && parsed.all? { |value| value.is_a?(Integer) && value >= 0 }
      parsed
    else
      [0, 0]
    end
  rescue Errno::ENOENT, JSON::ParserError
    [0, 0]
  end

  def save(cursor, retry_after)
    FileUtils.mkdir_p(@state_path.dirname)
    Tempfile.create("probe-", @state_path.dirname) do |file|
      file.write(JSON.generate([cursor, retry_after]))
      file.flush
      file.fsync
      File.rename(file.path, @state_path)
    end
  end
end
