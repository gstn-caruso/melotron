require "fileutils"
require "json"
require "tempfile"

# The automatic importer only publishes additions and changed file revisions
# observed twice, at least a minute apart. The local journal survives restarts.
class StableLibraryChanges
  BATCH_SIZE = 50
  MIN_OBSERVATION_INTERVAL = 1.minute
  MEDIA_EXTENSIONS = LibraryEntryInterpreter::AUDIO + LibraryEntryInterpreter::VIDEO
  TEMPORARY_SUFFIX = /(?:\.(?:part|partial|tmp|download|crdownload|incomplete)|~)\z/i

  def initialize(source_key, state_path: Rails.root.join("storage", "library-observations", "#{source_key}.json"),
    limit: BATCH_SIZE)
    @source_key, @state_path, @limit = source_key, Pathname(state_path), limit.clamp(1, BATCH_SIZE)
  end

  def files(tree)
    previous = observations
    now = Time.current.to_i
    indexed = MediaItem.where(source_key: @source_key, available: true)
      .pluck(:relative_path, :byte_size, :file_modified_at)
      .to_h { |path, size, modified| [path, MediaFileRevision.new(size, modified)] }
    current = {}
    candidates = []
    tree.each_file do |path, stat|
      relative = tree.relative(path)
      next unless media_file?(relative, stat)
      revision = MediaFileRevision.from_stat(stat)
      next if indexed[relative] == revision

      signature = [revision.byte_size, revision.file_modified_at.utc.iso8601(6)]
      prior = previous[relative]
      first_seen = prior[2] if prior.is_a?(Array) && prior[0, 2] == signature &&
        prior[2].is_a?(Integer) && prior[2] <= now
      current[relative] = [*signature, first_seen || now]
      if first_seen && now - first_seen >= MIN_OBSERVATION_INTERVAL.to_i && candidates.size < @limit
        candidates << [path, stat]
      end
    end
    save(current)
    candidates
  end

  def unchanged?(tree, path, stat)
    return false unless tree.regular_file?(path)

    actual = File.lstat(path)
    actual.file? && MediaFileRevision.from_stat(actual) == MediaFileRevision.from_stat(stat)
  rescue SystemCallError
    false
  end

  private

  def media_file?(relative, stat)
    parts = relative.split("/")
    filename = parts.pop
    extension = File.extname(filename)
    stat.size.positive? && MEDIA_EXTENSIONS.include?(extension.downcase) &&
      !File.basename(filename, extension).match?(TEMPORARY_SUFFIX) &&
      parts.none? { |name| name.casecmp?("tmp") || name.match?(TEMPORARY_SUFFIX) }
  end

  def observations
    value = JSON.parse(@state_path.read)
    value.is_a?(Hash) ? value : {}
  rescue Errno::ENOENT, JSON::ParserError
    {}
  end

  def save(values)
    FileUtils.mkdir_p(@state_path.dirname)
    Tempfile.create("observations-", @state_path.dirname) do |file|
      file.write(JSON.generate(values))
      file.flush
      file.fsync
      File.rename(file.path, @state_path)
    end
  end
end
