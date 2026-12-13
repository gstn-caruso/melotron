class LibraryIndex < ApplicationRecord
  self.table_name = "library_indexes"

  def self.folders_for(source)
    folders = find_by(source_key: source.key)&.folders
    folders ||= MediaItem.in_source(source).where("instr(relative_path, '/') > 0").distinct.pluck(:category)
    folders.sort_by { |name| [MediaText.normalize(name), name] }
  end
end
