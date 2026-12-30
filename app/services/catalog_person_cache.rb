require "securerandom"

# Linux runtime: anchor every path component to an open directory descriptor.
# No symlink (including an ancestor) can redirect a cache read or write.
class CatalogPersonCache
  def initialize(directory)
    @directory = File.absolute_path(directory.to_s)
  end

  def read(name, limit)
    return unless basename?(name)
    in_directory do |directory|
      File.open("#{directory}/#{name}", File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |file|
        file.binmode
        stat = file.stat
        next unless stat.file? && stat.nlink == 1 && stat.size <= limit
        bytes = file.read(limit + 1)
        bytes if bytes && bytes.bytesize <= limit
      end
    end
  rescue SystemCallError, IOError
    nil
  end

  def write(name, bytes)
    return false unless basename?(name)
    in_directory(create: true) do |directory|
      temporary = "#{directory}/.person-#{SecureRandom.hex(16)}"
      begin
        File.open(temporary, File::WRONLY | File::CREAT | File::EXCL | File::NOFOLLOW, 0o600) do |file|
          file.binmode
          file.write(bytes)
          file.flush
        end
        File.rename(temporary, "#{directory}/#{name}")
        true
      ensure
        File.unlink(temporary) rescue nil
      end
    end
  rescue SystemCallError, IOError
    false
  end

  private

  def basename?(name) = name.is_a?(String) && name.match?(/\A(?:profile\.json|[0-9a-f]{64}\.webp)\z/)

  def in_directory(create: false, &block)
    File.open("/", File::RDONLY | File::NOFOLLOW) do |root|
      descend(root, @directory.split("/").reject(&:empty?), create, &block)
    end
  end

  def descend(parent, components, create, &block)
    anchor = "/proc/self/fd/#{parent.fileno}"
    return yield(anchor) if components.empty?
    path = "#{anchor}/#{components.first}"
    if create
      begin
        Dir.mkdir(path, 0o700)
      rescue Errno::EEXIST
        # Open with NOFOLLOW below, including when an existing path is a link.
      end
    end
    File.open(path, File::RDONLY | File::NOFOLLOW | File::NONBLOCK) do |directory|
      next unless directory.stat.directory?
      descend(directory, components.drop(1), create, &block)
    end
  end
end
