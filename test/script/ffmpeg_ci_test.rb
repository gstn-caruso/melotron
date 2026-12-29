require "minitest/autorun"
require "tmpdir"
require_relative "../../script/ffmpeg_ci"

class FfmpegCiTest < Minitest::Test
  def test_only_accepts_sha256_archives_from_the_official_ubuntu_pool
    digest = Digest::SHA256.hexdigest("package")
    directory = "'http://azure.archive.ubuntu.com/ubuntu/pool/universe/f/ffmpeg/ffmpeg_6.1.1_amd64.deb'"
    line = "#{directory} ffmpeg_7%3a6.1.1_amd64.deb 7 SHA256:#{digest}"
    packages = FfmpegCi::Plan.parse("Reading package lists...\n#{line}\n")
    assert_equal ["ffmpeg_7%3a6.1.1_amd64.deb"], packages.map(&:name)
    assert_equal digest, packages.first.sha256

    assert_nil FfmpegCi::Plan.parse(line.sub("azure.archive.ubuntu.com", "example.org"))
    assert_nil FfmpegCi::Plan.parse(line.sub("SHA256:", "MD5Sum:"))
    assert_nil FfmpegCi::Plan.parse(line.sub("ffmpeg_7%3a6.1.1_amd64.deb", "../ffmpeg.deb"))
    assert_nil FfmpegCi::Plan.parse("#{line}\n#{line.sub("azure.archive.ubuntu.com", "example.org")}")
    assert_nil FfmpegCi::Plan.parse("No packages")
  end

  def test_github_ubuntu_mirrorlist_is_accepted_only_for_known_official_mirrors
    line = "'mirror+file:/etc/apt/apt-mirrors.txt/pool/universe/f/ffmpeg/ffmpeg_6.1.1_amd64.deb' ffmpeg_7%3a6.1.1_amd64.deb 7 SHA256:#{'a' * 64}"
    mirrors = "http://azure.archive.ubuntu.com/ubuntu/ priority:1\nhttps://archive.ubuntu.com/ubuntu priority:2"
    assert_equal 1, FfmpegCi::Plan.parse(line, mirrors: mirrors).size
    # Both Azure and the AWS region actually observed in CI use Canonical's
    # official archive; never accept a lookalike or a third-party mirror.
    assert_equal 1, FfmpegCi::Plan.parse(line, mirrors: mirrors.sub("azure.archive.ubuntu.com", "us-west-2.ec2.archive.ubuntu.com")).size
    assert_nil FfmpegCi::Plan.parse(line, mirrors: mirrors.sub("azure.archive.ubuntu.com", "us-west-2.ec2.archive.ubuntu.com.evil.test"))
    assert_nil FfmpegCi::Plan.parse(line)
    assert_nil FfmpegCi::Plan.parse(line, mirrors: mirrors + "\nhttps://example.org/ubuntu")
    assert_nil FfmpegCi::Plan.parse(line, mirrors: "http://azure.archive.ubuntu.com/other")
    assert_nil FfmpegCi::Plan.parse(line.sub("apt-mirrors.txt", "unknown.txt"), mirrors: mirrors)
  end

  def test_cache_key_includes_the_signed_dependency_plan_and_runner_policy
    original = FfmpegCi::Package.new(name: "ffmpeg_1_amd64.deb", size: 7, sha256: "a" * 64)
    changed = FfmpegCi::Package.new(name: original.name, size: 7, sha256: "b" * 64)
    first = FfmpegCi::Plan.key([original], ["Ubuntu", "x64", "image1", "sources1"])
    assert_equal first, FfmpegCi::Plan.key([original], ["Ubuntu", "x64", "image1", "sources1"])
    refute_equal first, FfmpegCi::Plan.key([changed], ["Ubuntu", "x64", "image1", "sources1"])
    refute_equal first, FfmpegCi::Plan.key([original], ["Ubuntu", "x64", "image2", "sources1"])
    refute_equal first, FfmpegCi::Plan.key([original], ["Ubuntu", "x64", "image1", "sources2"])
  end

  def test_only_reuses_regular_archives_with_matching_size_and_sha256
    Dir.mktmpdir do |directory|
      package = FfmpegCi::Package.new(name: "ffmpeg_1_amd64.deb", size: 7, sha256: Digest::SHA256.hexdigest("package"))
      path = File.join(directory, package.name)
      refute package.valid_in?(directory)
      File.write(path, "package")
      assert package.valid_in?(directory)
      File.write(path, "bad hash!")
      refute package.valid_in?(directory)
      File.write(path, "badbut7")
      refute package.valid_in?(directory)
      target = File.join(directory, "untrusted")
      File.write(target, "package")
      File.delete(path)
      File.symlink(target, path)
      refute package.valid_in?(directory)
    end
  end

  def test_capability_guard_requires_matching_versions_and_real_encoder_filter_list
    output = {
      ["ffmpeg", "-version"] => "ffmpeg version 6.1.1-3ubuntu5\n",
      ["ffprobe", "-version"] => "ffprobe version 6.1.1-3ubuntu5\n",
      ["ffmpeg", "-hide_banner", "-encoders"] => FfmpegCi::Capabilities::ENCODERS.map { |encoder| " V..... #{encoder} example" }.join("\n"),
      ["ffmpeg", "-hide_banner", "-filters"] => FfmpegCi::Capabilities::FILTERS.map { |filter| " ... #{filter} |->V example" }.join("\n")
    }
    command = ->(*args) { output[args] }
    assert FfmpegCi::Capabilities.new(command).available?
    output[["ffprobe", "-version"]] = "ffprobe version 5.1\n"
    refute FfmpegCi::Capabilities.new(command).available?
    output[["ffprobe", "-version"]] = "ffprobe version 6.1.1-3ubuntu5\n"
    output[["ffmpeg", "-hide_banner", "-encoders"]] = " V..... libx264 example"
    refute FfmpegCi::Capabilities.new(command).available?
  end
end

class FfmpegCiRunnerTest < Minitest::Test
  class AptFake
    attr_reader :requests

    def initialize(archives)
      @archives = archives
      @requests = []
      @installed = false
    end

    def capture(*arguments)
      return nil unless @installed

      case arguments.last
      when "-version"
        "#{arguments.first} version 6.1.1-3ubuntu5\n"
      when "-encoders"
        FfmpegCi::Capabilities::ENCODERS.map { |codec| " V..... #{codec}" }.join("\n")
      when "-filters"
        FfmpegCi::Capabilities::FILTERS.map { |filter| " ... #{filter}" }.join("\n")
      end
    end

    def run(*arguments)
      @requests << arguments
      if arguments.include?("--download-only")
        File.write(File.join(@archives, "dep_1_amd64.deb"), "dependency")
      else
        @installed = true
      end
      true
    end

    def run!(*arguments)
      @requests << arguments
      FileUtils.cp(arguments[-2], arguments[-1]) if arguments[1] == "install"
      true
    end
  end

  def test_only_valid_debs_reach_apt_cache_and_missing_packages_are_downloaded
    Dir.mktmpdir do |directory|
      archives = File.join(directory, "apt-archives")
      cache = File.join(directory, "melotron-ffmpeg-debs")
      FileUtils.mkdir_p([archives, cache])
      packages = [
        FfmpegCi::Package.new(name: "ffmpeg_1_amd64.deb", size: 7, sha256: Digest::SHA256.hexdigest("package")),
        FfmpegCi::Package.new(name: "dep_1_amd64.deb", size: 10, sha256: Digest::SHA256.hexdigest("dependency"))
      ]
      File.write(File.join(cache, packages.first.name), "package")
      File.write(File.join(cache, packages.last.name), "malicious!")
      File.write(File.join(directory, "melotron-ffmpeg-plan.json"), JSON.generate(packages.map(&:to_h)))
      output = File.join(directory, "output")
      old = ENV.to_h.slice("RUNNER_TEMP", "GITHUB_OUTPUT")
      ENV.update("RUNNER_TEMP" => directory, "GITHUB_OUTPUT" => output)
      executor = AptFake.new(archives)
      FfmpegCi::Runner.new(command: executor, archives: archives).install
      copied = executor.requests.select { |args| args[1] == "install" }
      assert_equal 1, copied.size
      assert_equal packages.first.name, File.basename(copied.first.last)
      assert executor.requests.any? { |args| args.include?("--download-only") }
      assert executor.requests.any? { |args| args.first(2) == ["sudo", "apt-get"] && !args.include?("--download-only") && args.include?("install") }
      assert packages.all? { |package| package.valid_in?(cache) }
      assert_equal "cache_valid=true\n", File.read(output)
    ensure
      %w[RUNNER_TEMP GITHUB_OUTPUT].each { |key| ENV[key] = old&.[](key) }
    end
  end
end
