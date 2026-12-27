class LibrarySnapshot < Data.define(:folders, :collections, :entries)
  Entry = Data.define(:collection_path, :attributes)
end
