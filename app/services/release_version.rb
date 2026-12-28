class ReleaseVersion
  TAG = /\Av(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z/

  def self.current
    @current = read(Rails.root.join("RELEASE_VERSION")) unless defined?(@current)
    @current
  end

  def self.read(path)
    tag = path.read.strip
    tag if TAG.match?(tag)
  rescue Errno::ENOENT
    nil
  end
end
