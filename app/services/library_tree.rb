class LibraryTree
  attr_reader :root, :folders

  def initialize(root)
    @root = root
    @directories = {}
    @folders = []
  end

  def each_file(&block)
    return enum_for(__method__) unless block

    @folders = []
    walk(@root, &block)
  end

  def children(directory)
    @directories[directory] ||= Dir.children(directory).sort
  end

  def relative(path)
    path.delete_prefix("#{@root.chomp("/")}/")
  end

  private

  def walk(directory, &block)
    children(directory).each do |name|
      next if name.start_with?(".")

      path = File.join(directory, name)
      stat = File.lstat(path)
      if stat.directory?
        @folders << name if directory == @root
        walk(path, &block)
      elsif stat.file?
        yield path, stat
      end
    end
  end
end
