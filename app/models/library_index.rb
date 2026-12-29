class LibraryIndex < ApplicationRecord
  self.table_name = "library_indexes"

  def self.folders_for(source)
    folders_for_key(source.key)
  end

  def self.folders_for_key(source_key)
    folders = find_by(source_key: source_key)&.folders
    folders ||= MediaItem.in_source_key(source_key).where("instr(relative_path, '/') > 0").distinct.pluck(:category)
    folders.sort_by { |name| [MediaText.normalize(name), name] }
  end
end
