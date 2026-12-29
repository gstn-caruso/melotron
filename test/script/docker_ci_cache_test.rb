require "minitest/autorun"
require "yaml"

class DockerCiCacheTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SCOPE = "melotron-docker-linux-amd64-v1"

  def setup
    @workflow = YAML.safe_load_file(File.join(ROOT, ".github/workflows/ci.yml"))
    @steps = @workflow.fetch("jobs").fetch("docker").fetch("steps")
  end

  def test_buildx_loads_current_checkout_for_smoke_and_never_pushes_an_image
    setup = @steps.find { |step| step.fetch("uses", "").start_with?("docker/setup-buildx-action@") }
    build = @steps.find { |step| step.fetch("uses", "").start_with?("docker/build-push-action@") }
    refute_nil setup
    refute_nil build
    [setup, build].each { |step| assert_match(/@[0-9a-f]{40}\z/, step.fetch("uses")) }
    options = build.fetch("with")
    assert_equal ".", options.fetch("context")
    assert_equal "Dockerfile.yml", options.fetch("file")
    assert_equal "linux/amd64", options.fetch("platforms")
    assert_equal true, options.fetch("load")
    assert_equal false, options.fetch("push")
    assert_equal true, options.fetch("pull")
    assert_equal "melotron:ci", options.fetch("tags")
    assert_equal "MELOTRON_VERSION=v0.0.0", options.fetch("build-args")
    assert_empty options.keys & %w[secrets secret-envs secret-files]
  end

  def test_main_push_is_the_only_cache_writer_and_pull_requests_only_restore
    options = @steps.find { |step| step.fetch("uses", "").start_with?("docker/build-push-action@") }.fetch("with")
    assert_equal "type=gha,scope=#{SCOPE},timeout=1m", options.fetch("cache-from")
    assert_equal "${{ github.event_name == 'push' && github.ref == 'refs/heads/main' && github.run_attempt == 1 && 'type=gha,scope=#{SCOPE},mode=max,ignore-error=true,timeout=3m' || '' }}", options.fetch("cache-to")
    assert_equal({ "contents" => "read" }, @workflow.fetch("permissions"))
    assert_equal({ "persist-credentials" => false }, @steps.first.fetch("with"))
    ignore = File.readlines(File.join(ROOT, ".dockerignore"), chomp: true)
    %w[.git .env* .bundle config/master.key config/credentials.yml.enc config/credentials/*.key storage].each { |path| assert_includes ignore, path }
  end

  def test_full_docker_verification_remains_required_with_or_without_a_cache
    assert_equal %w[docker rails], @workflow.fetch("jobs").keys.sort
    commands = @steps.filter_map { |step| step["run"] }.join("\n")
    assert_includes commands, 'org.opencontainers.image.version'
    assert_includes commands, 'docker run --detach --publish 127.0.0.1::3000'
    assert_includes commands, 'SECRET_KEY_BASE="$(openssl rand -hex 64)"'
    assert_includes commands, '/rails/RELEASE_VERSION'
    assert_includes commands, "ruby -e 'print RUBY_VERSION'"
    assert_includes commands, 'http://$address/up'
    assert_includes commands, 'trap \'docker rm -f "$container" >/dev/null\' EXIT'
    refute @steps.any? { |step| step["continue-on-error"] == true }
  end
end
