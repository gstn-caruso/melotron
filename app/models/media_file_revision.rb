MediaFileRevision = Data.define(:byte_size, :file_modified_at) do
  def self.of(record)
    new(record.byte_size, record.file_modified_at)
  end

  def self.from_stat(stat)
    new(stat.size, stat.mtime.floor(6))
  end

  def artifact_key
    [file_modified_at.to_f, byte_size]
  end
end
