# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "open3"
require "uri"

module FfmpegCi
  PACKAGE_NAME = /\A[a-zA-Z0-9.+_~:%-]+\.deb\z/
  OFFICIAL_HOSTS = %w[archive.ubuntu.com azure.archive.ubuntu.com security.ubuntu.com].freeze
  UBUNTU_MIRRORLIST = "/etc/apt/apt-mirrors.txt"
  REGIONAL_UBUNTU_MIRROR = /\A[a-z]{2}-[a-z]+(?:-[a-z]+)*-\d+\.ec2\.archive\.ubuntu\.com\z/

  Package = Data.define(:name, :size, :sha256) do
    def valid_in?(directory)
      return false unless PACKAGE_NAME.match?(name) && File.directory?(directory) && !File.symlink?(directory)

      path = File.join(directory, name)
      File.lstat(path).file? && File.size(path) == size && Digest::SHA256.file(path).hexdigest == sha256
    rescue SystemCallError
      false
    end
  end

  module Plan
    def self.parse(output, mirrors: nil)
      lines = output.lines.select { |line| line.start_with?("'") }
      return nil if lines.empty?

      packages = lines.map do |line|
        match = /\A'([^']+)' (\S+) (\d+) SHA256:([0-9a-f]{64})\s*\z/.match(line)
        return nil unless match

        uri = URI.parse(match[1])
        return nil unless official_archive?(uri, mirrors) && PACKAGE_NAME.match?(match[2])

        Package.new(name: match[2], size: Integer(match[3]), sha256: match[4])
      end
      return nil unless packages.map(&:name).uniq.size == packages.size

      packages.sort_by(&:name)
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    def self.official_archive?(uri, mirrors)
      return false unless uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
      return true if official_host?(uri) && uri.path.start_with?("/ubuntu/pool/")

      uri.scheme == "mirror+file" && uri.host.nil? && uri.path.start_with?("#{UBUNTU_MIRRORLIST}/pool/") &&
        official_mirrorlist?(mirrors)
    end

    def self.official_host?(uri)
      %w[http https].include?(uri.scheme) && (OFFICIAL_HOSTS.include?(uri.host) || REGIONAL_UBUNTU_MIRROR.match?(uri.host.to_s)) &&
        uri.userinfo.nil? && uri.query.nil? && uri.fragment.nil?
    end

    def self.official_mirrorlist?(content)
      return false unless content

      lines = content.lines.map { |line| line.split("#", 2).first.to_s.strip }.reject(&:empty?)
      lines.any? && lines.all? do |line|
        uri_text, *tags = line.split
        uri = URI.parse(uri_text)
        official_host?(uri) && %w[/ubuntu /ubuntu/].include?(uri.path) &&
          tags.all? { |tag| /\Apriority:\d+\z/.match?(tag) }
      end
    rescue URI::InvalidURIError
      false
    end

    def self.key(packages, policy)
      "ffmpeg-deb-v1-#{Digest::SHA256.hexdigest(JSON.generate([policy, packages.map(&:to_h)]))}"
    end
  end

  class Capabilities
    ENCODERS = %w[libvpx libvpx-vp9 libx264 libwebp ac3 flac aac libvorbis srt webvtt].freeze
    FILTERS = %w[color anullsrc testsrc2 sine scale].freeze

    def initialize(command)
      @command = command
    end

    def available?
      version = @command.call("ffmpeg", "-version")&.match(/\Affmpeg version (\S+)/)&.[](1)
      probe = @command.call("ffprobe", "-version")&.match(/\Affprobe version (\S+)/)&.[](1)
      return false unless version && version == probe && version.match?(/\An?\d+\.\d+/)
      return false if (version.delete_prefix("n").split(".").first(2).map(&:to_i) <=> [6, 1]) == -1

      names_present?("encoders", ENCODERS) && names_present?("filters", FILTERS)
    end

    private

    def names_present?(kind, required)
      output = @command.call("ffmpeg", "-hide_banner", "-#{kind}")
      output && required.all? { |name| output.lines.any? { |line| line.split[1] == name } }
    end
  end

  class Command
    def capture(*args)
      out, status = Open3.capture2(*args)
      out if status.success?
    rescue Errno::ENOENT
      nil
    end

    def run(*args)
      system(*args)
    end

    def run!(*args)
      system(*args, exception: true)
    end
  end

  class Runner
    APT = %w[sudo apt-get -o Acquire::ForceHash=sha256].freeze
    INSTALL = %w[--yes --no-install-recommends --reinstall install ffmpeg].freeze
    ARCHIVES = "/var/cache/apt/archives"

    def initialize(command: Command.new, archives: ARCHIVES)
      @command = command
      @archives = archives
      @temporary = ENV.fetch("RUNNER_TEMP")
      @cache = File.join(@temporary, "melotron-ffmpeg-debs")
      @manifest = File.join(@temporary, "melotron-ffmpeg-plan.json")
      @output = ENV.fetch("GITHUB_OUTPUT")
      @capabilities = Capabilities.new(@command.method(:capture))
    end

    def prepare
      if @capabilities.available?
        puts "FFmpeg y ffprobe con las capacidades requeridas ya están instalados."
        write_output("cache_key", "")
        return
      end

      # Resolver siempre contra índices recientes y autenticados; no cachear
      # metadatos APT ni recuperar versiones anteriores con claves parciales.
      refresh
      output = @command.capture(*APT, "--print-uris", *INSTALL)
      packages = output && Plan.parse(output, mirrors: File.file?(UBUNTU_MIRRORLIST) ? File.read(UBUNTU_MIRRORLIST) : nil)
      if packages
        File.write(@manifest, JSON.generate(packages.map(&:to_h)))
        policy = [ENV["RUNNER_OS"], ENV["RUNNER_ARCH"], ENV["ImageOS"], ENV["ImageVersion"],
          File.read("/etc/os-release"), @command.capture("dpkg", "--print-architecture"), @command.capture("apt-cache", "policy"),
          apt_source_policy]
        write_output("cache_key", Plan.key(packages, policy))
      else
        puts "Plan SHA256 oficial no disponible; instalación normal sin caché."
        write_output("cache_key", "")
      end
    end

    def install
      if @capabilities.available?
        write_output("cache_valid", "false")
        return
      end

      packages = File.file?(@manifest) ? JSON.parse(File.read(@manifest), symbolize_names: true).map { |entry| Package.new(**entry) } : []
      cache_valid = false
      if packages.any?
        restore(packages)
        if @command.run(*APT, "--download-only", *INSTALL)
          cache_valid = save_valid_archives(packages)
        end
      end

      # APT resuelve y verifica las dependencias de nuevo incluso en cache-hit.
      # El flujo habitual se conserva como fallback si el plan dejó de servir.
      unless @command.run(*APT, *INSTALL)
        cache_valid = false
        refresh
        @command.run!(*APT, *INSTALL)
      end
      abort "FFmpeg/ffprobe no cumplen las capacidades requeridas por las pruebas." unless @capabilities.available?

      write_output("cache_valid", cache_valid.to_s)
    end

    private

    def restore(packages)
      count = 0
      packages.each do |package|
        next unless package.valid_in?(@cache)

        # El nombre proviene de las listas APT autenticadas, no del tar cacheado.
        @command.run!("sudo", "install", "-m", "0644", "--", File.join(@cache, package.name), File.join(@archives, package.name))
        count += 1
      end
      puts "Archivos .deb validados y reutilizados: #{count}/#{packages.size}"
    end

    def save_valid_archives(packages)
      return false unless packages.all? { |package| package.valid_in?(@archives) }

      # Sólo archivos .deb de este plan, jamás listas, ejecutables ni symlinks.
      FileUtils.rm_rf(@cache)
      FileUtils.mkdir_p(@cache)
      packages.each do |package|
        FileUtils.cp(File.join(@archives, package.name), @cache)
      end
      true
    end

    def apt_source_policy
      files = ["/etc/apt/sources.list", "/etc/apt/preferences", UBUNTU_MIRRORLIST] +
        Dir.glob("/etc/apt/{sources.list.d,preferences.d}/*").sort
      files.select { |file| File.file?(file) }.map { |file| [file, Digest::SHA256.file(file).hexdigest] }
    end

    def refresh
      @command.run!(*APT, "-o", "Acquire::Languages=none", "update")
    end

    def write_output(name, value)
      File.open(@output, "a") { |file| file.puts "#{name}=#{value}" }
    end
  end
end

if $PROGRAM_NAME == __FILE__
  runner = FfmpegCi::Runner.new
  case ARGV
  when ["prepare"] then runner.prepare
  when ["install"] then runner.install
  else abort "Uso: ruby script/ffmpeg_ci.rb prepare|install"
  end
end
