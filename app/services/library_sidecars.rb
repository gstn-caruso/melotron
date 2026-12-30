class LibrarySidecars
  ART = %w[.jpg .jpeg .png .webp].freeze
  SUBTITLES = %w[.vtt .srt].freeze

  def initialize(tree, metadata_reader:)
    @tree = tree
    @metadata_reader = metadata_reader
    @metadata = {}
  end

  def metadata(directory, *names)
    name = names.find do |candidate|
      @tree.children(directory).include?(candidate) && @tree.regular_file?(File.join(directory, candidate))
    end
    return {} unless name

    path = File.join(directory, name)
    @metadata[path] ||= @metadata_reader.read(path)
  end

  def artwork(directory, stems)
    files = @tree.children(directory)
    name = stems.flat_map { |stem| ART.map { |extension| "#{stem.downcase}#{extension}" } }
      .filter_map { |candidate| files.find { |file| file.downcase == candidate && @tree.regular_file?(File.join(directory, file)) } }.first
    @tree.relative(File.join(directory, name)) if name
  end

  def subtitles_for(path, stem)
    directory = File.dirname(path)
    @tree.children(directory).filter_map do |name|
      ext = File.extname(name).downcase
      next unless SUBTITLES.include?(ext)
      next unless name.start_with?("#{stem}.") || name == "#{stem}#{ext}"

      candidate = File.join(directory, name)
      @tree.relative(candidate) if @tree.regular_file?(candidate)
    end
  end
end
