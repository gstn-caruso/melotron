require "digest"
require "open3"
require "uri"

class MediaSource
  class Unavailable < StandardError; end

  def initialize(location: ENV["MELOTRON_MEDIA_SOURCE"], mount: ENV["MELOTRON_SMB_MOUNT"])
    @location = location.to_s.strip
    @mount = mount.presence
  end

  def configured?
    @location.present?
  end

  def key
    Digest::SHA256.hexdigest(@location)
  end

  def label
    return unless configured?
    return @location unless smb?

    uri = smb_uri
    "smb://#{uri.host}#{URI::DEFAULT_PARSER.unescape(uri.path)}"
  rescue Unavailable
    I18n.t("messages.source_smb")
  end

  def root
    @root ||= begin
      raise Unavailable, I18n.t("messages.source_unconfigured") unless configured?

      path = smb? ? smb_mount : File.expand_path(@location, Rails.root)
      real_path = File.realpath(path)
      raise Unavailable, I18n.t("messages.source_folder") unless File.directory?(real_path)

      real_path
    end
  rescue SystemCallError
    raise Unavailable, I18n.t("messages.source_unreadable")
  end

  def file(relative_path)
    base = root
    path = File.realpath(File.join(base, relative_path))
    return path if path.start_with?("#{base.chomp("/")}/") && File.file?(path) && File.readable?(path)

    raise Unavailable, I18n.t("messages.source_outside")
  rescue SystemCallError
    raise Unavailable, I18n.t("messages.source_missing")
  end

  private

  def smb?
    @location.start_with?("smb://")
  end

  def smb_uri
    uri = URI.parse(@location)
    if uri.host.blank? || uri.path.to_s.split("/").reject(&:empty?).empty? || uri.userinfo || uri.query || uri.fragment
      raise Unavailable, I18n.t("messages.source_smb_invalid")
    end

    uri
  rescue URI::InvalidURIError
    raise Unavailable, I18n.t("messages.source_smb_encoded")
  end

  def smb_mount
    smb_uri
    return @mount if @mount

    output, status = Open3.capture2e({ "LC_ALL" => "C" }, "gio", "info", "--attributes=standard::type", @location)
    local_path = output.lines.find { |line| line.start_with?("local path: ") }&.delete_prefix("local path: ")&.strip
    return local_path if status.success? && local_path.present?

    raise Unavailable, I18n.t("messages.source_smb_mount")
  rescue Errno::ENOENT
    raise Unavailable, I18n.t("messages.source_smb_mount_missing")
  end
end
