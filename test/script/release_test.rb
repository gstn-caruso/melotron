require "minitest/autorun"
require "tmpdir"
require "stringio"
require "yaml"
require_relative "../../script/release"

class ReleaseTest < Minitest::Test
  class Remote
    attr_reader :tags, :releases, :writes, :titles, :queried
    attr_accessor :heads, :fail_draft_once

    def initialize
      @tags = {}
      @releases = {}
      @writes = []
      @titles = {}
      @queried = []
      @heads = []
    end

    def main_head
      heads.size > 1 ? heads.shift : heads.first
    end

    def tag_commit(tag) = tags[tag]

    def merged_pull_request_title(commit)
      queried << commit
      titles[commit]
    end

    def release(tag)
      releases[tag]&.then do |record|
        { "isDraft" => record.fetch(:draft), "targetCommitish" => record.fetch(:target),
          "assets" => record.key?(:asset) ? [{ "name" => Release::DOCKERFILE }] : [] }
      end
    end

    def reserve_tag(tag, commit)
      raise "duplicate tag" if tags.key?(tag)

      writes << [:tag, tag, commit]
      tags[tag] = commit
      system("git", "tag", tag, commit, exception: true)
    end

    def create_draft(tag, commit, previous, notes: nil)
      writes << [:draft, tag, commit, previous]
      if fail_draft_once
        self.fail_draft_once = false
        raise Release::Error, "draft interrupted"
      end

      raise "wrong tag" unless tags[tag] == commit
      releases[tag] = { draft: true, target: commit, notes: notes }
    end

    def upload_asset(tag)
      writes << [:upload, tag]
      raise "would overwrite" if releases.fetch(tag).key?(:asset)

      releases.fetch(tag)[:asset] = File.binread(Release::DOCKERFILE)
    end

    def verify_asset!(tag)
      raise Release::Error, "wrong asset" unless releases.fetch(tag).fetch(:asset) == File.binread(Release::DOCKERFILE)
    end

    def publish(tag)
      writes << [:publish, tag]
      releases.fetch(tag)[:draft] = false
    end
  end

  def setup
    @directory = Dir.mktmpdir("melotron-release-test")
    @original = Dir.pwd
    Dir.chdir(@directory)
    git("init", "--initial-branch=main")
    git("config", "user.email", "test@example.invalid")
    git("config", "user.name", "Release Test")
    @remote = Remote.new
    @base = commit("chore: initial")
    tag("v1.2.3", @base)
    @remote.releases["v1.2.3"] = { draft: false, target: @base, asset: File.binread(Release::DOCKERFILE) }
  end

  def teardown
    Dir.chdir(@original)
    FileUtils.remove_entry(@directory)
  end

  def test_skipped_intermediate_feature_and_final_fix_bump_minor_once
    feature = commit("feat: catalog")
    last = commit("fix: detail")
    result = publish(last)

    assert_equal "v1.3.0", result
    assert_equal [[:tag, result, last], [:draft, result, last, "v1.2.3"],
      [:upload, result], [:publish, result]], @remote.writes
    assert_equal [last, feature], @remote.queried
    assert_equal File.binread(Release::DOCKERFILE), @remote.releases.fetch(result).fetch(:asset)
  end

  def test_breaking_intermediate_commit_or_pr_title_is_not_lost
    feature = commit("chore: merged PR")
    @remote.titles[feature] = "feat(api)!: incompatible protocol"
    last = commit("fix: follow-up")
    assert_equal "v2.0.0", publish(last)
  end

  def test_breaking_footer_in_a_merged_side_commit_is_counted
    git("switch", "-c", "change")
    commit("fix: protocol\n\nBREAKING CHANGE: incompatible values")
    git("switch", "main")
    git("merge", "--no-ff", "change", "-m", "merge work")
    last = commit("fix: next")
    assert_equal "v2.0.0", publish(last)
  end

  def test_nonconventional_merge_title_can_carry_minor_from_its_pr
    first = commit("merge PR 12")
    @remote.titles[first] = "feat: discovery"
    last = commit("fix: later")
    assert_equal "v1.3.0", publish(last)
  end

  def test_unrelated_higher_tag_does_not_define_next_version
    git("switch", "-c", "unrelated")
    unrelated = commit("feat: side")
    tag("v99.0.0", unrelated)
    git("switch", "main")
    last = commit("fix: actual")
    assert_equal "v1.2.4", publish(last)
  end

  def test_existing_tag_collision_on_another_branch_fails_without_mutation
    git("switch", "-c", "unrelated")
    tag("v1.2.4", commit("fix: side"))
    git("switch", "main")
    last = commit("fix: actual")
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  def test_remote_tag_conflict_not_in_local_checkout_fails_without_mutation
    last = commit("fix: actual")
    @remote.tags["v1.2.4"] = @base
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  def test_initial_version_without_reachable_tags
    git("tag", "-d", "v1.2.3")
    @remote.tags.delete("v1.2.3")
    assert_equal "v0.1.0", publish(commit("feat: first"))
  end

  def test_obsolete_ci_and_checkout_mismatch_never_publish
    last = commit("fix: actual")
    assert_nil publish(last, heads: [@base])
    assert_raises(Release::Error) { publish(@base, heads: [@base]) }
    assert_empty @remote.writes
  end

  def test_head_changed_between_version_calculation_and_first_write
    last = commit("feat: actual")
    assert_nil publish(last, heads: [last, @base])
    assert_empty @remote.writes
  end

  def test_dirty_asset_is_rejected_before_first_write
    last = commit("fix: actual")
    File.write(Release::DOCKERFILE, "wrong")
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  def test_reserved_tag_after_interrupted_draft_creation_is_resumed
    last = commit("feat: actual")
    @remote.fail_draft_once = true
    assert_raises(Release::Error) { publish(last) }
    assert_equal last, @remote.tags["v1.3.0"]
    assert_equal "v1.3.0", publish(last)
    assert_equal 1, @remote.writes.count { |write| write.first == :tag }

    before = @remote.writes.dup
    assert_equal "v1.3.0", publish(last)
    assert_equal before, @remote.writes
  end

  def test_reserved_feature_tag_is_version_floor_but_not_public_notes_anchor
    feature = commit("feat: feature in interrupted release")
    @remote.fail_draft_once = true
    assert_raises(Release::Error) { publish(feature) }
    assert_equal feature, @remote.tags["v1.3.0"]
    refute @remote.releases.key?("v1.3.0")

    last = commit("fix: follow-up")
    assert_equal "v1.3.1", publish(last)
    assert_includes @remote.writes, [:draft, "v1.3.1", last, "v1.2.3"]
    refute_includes @remote.writes, [:draft, "v1.3.1", last, "v1.3.0"]
  end

  def test_partial_unpublished_draft_is_not_a_public_notes_anchor
    feature = commit("feat: feature in draft")
    tag("v1.3.0", feature)
    @remote.releases["v1.3.0"] = { draft: true, target: feature, asset: File.binread(Release::DOCKERFILE) }
    last = commit("fix: follow-up")
    assert_equal "v1.3.1", publish(last)
    assert_includes @remote.writes, [:draft, "v1.3.1", last, "v1.2.3"]
    assert @remote.releases.fetch("v1.3.0").fetch(:draft)
  end

  def test_published_release_missing_required_asset_is_not_a_complete_notes_anchor
    feature = commit("feat: incomplete publication")
    tag("v1.3.0", feature)
    @remote.releases["v1.3.0"] = { draft: false, target: feature }
    last = commit("fix: follow-up")
    assert_equal "v1.3.1", publish(last)
    assert_includes @remote.writes, [:draft, "v1.3.1", last, "v1.2.3"]
  end

  def test_no_public_release_uses_full_history_not_reserved_tag_for_notes
    @remote.releases.delete("v1.2.3")
    feature = commit("feat: interrupted first public release")
    tag("v1.3.0", feature)
    last = commit("fix: follow-up")
    assert_equal "v1.3.1", publish(last)
    assert_includes @remote.writes, [:draft, "v1.3.1", last, nil]
    notes = @remote.releases.fetch("v1.3.1").fetch(:notes)
    assert_includes notes, "chore: initial"
    assert_includes notes, "feat: interrupted first public release"
    assert_includes notes, "fix: follow-up"
  end

  def test_partial_draft_resumes_only_same_commit_and_keeps_existing_asset
    last = commit("fix: actual")
    tag("v1.2.4", last)
    @remote.releases["v1.2.4"] = { draft: true, target: last, asset: File.binread(Release::DOCKERFILE) }
    assert_equal "v1.2.4", publish(last)
    assert_equal [[:publish, "v1.2.4"]], @remote.writes
  end

  def test_tagless_partial_draft_at_validated_head_recovers
    last = commit("fix: actual")
    @remote.releases["v1.2.4"] = { draft: true, target: last }
    assert_equal "v1.2.4", publish(last)
    assert_equal [[:tag, "v1.2.4", last], [:upload, "v1.2.4"], [:publish, "v1.2.4"]], @remote.writes
  end

  def test_draft_mismatch_and_wrong_asset_are_never_overwritten
    last = commit("fix: actual")
    tag("v1.2.4", last)
    @remote.releases["v1.2.4"] = { draft: true, target: @base }
    assert_raises(Release::Error) { publish(last) }

    @remote.releases["v1.2.4"] = { draft: true, target: last, asset: "wrong" }
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  def test_mismatched_previous_draft_cannot_be_a_version_anchor
    last = commit("fix: actual")
    @remote.releases["v1.2.3"] = { draft: true, target: last }
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  def test_moved_previous_tag_detected_before_version_calculation
    last = commit("fix: actual")
    @remote.tags["v1.2.3"] = last
    assert_raises(Release::Error) { publish(last) }
    assert_empty @remote.writes
  end

  private

  def git(*arguments)
    output, status = Open3.capture2e("git", *arguments)
    raise output unless status.success?

    output
  end

  def commit(message)
    File.write(Release::DOCKERFILE, message)
    git("add", Release::DOCKERFILE)
    git("commit", "-m", message)
    git("rev-parse", "HEAD").strip
  end

  def tag(name, commit)
    git("tag", name, commit)
    @remote.tags[name] = commit
  end

  def publish(commit, heads: [commit])
    @remote.heads = heads
    Release::Publisher.new(hosting: @remote, output: StringIO.new).run(commit)
  end
end

class ReleaseWorkflowTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SHA = "a" * 40

  def test_only_exact_successful_main_push_can_reach_checkout
    repository = { "id" => 123, "full_name" => "owner/melotron" }
    run = { "name" => "CI y releases", "path" => ".github/workflows/ci.yml",
      "event" => "push", "head_branch" => "main", "head_sha" => SHA,
      "repository" => repository, "head_repository" => repository, "status" => "completed", "conclusion" => "success" }
    event = { "action" => "completed", "repository" => repository, "workflow_run" => run }
    workflow = YAML.safe_load_file(File.join(ROOT, ".github/workflows/release.yml"))
    preflight = workflow.fetch("jobs").fetch("release").fetch("steps").first.fetch("run")
    assert valid_event?(preflight, event)

    [
      { "event" => "pull_request" }, { "event" => "workflow_dispatch" }, { "head_branch" => "feature" },
      { "path" => ".github/workflows/evil.yml" }, { "name" => "other" }, { "conclusion" => "failure" },
      { "conclusion" => "cancelled" }, { "status" => "in_progress" }, { "head_sha" => "main" },
      { "head_sha" => "#{SHA}; echo injection" }, { "head_repository" => repository.merge("id" => 124) },
      { "repository" => repository.merge("full_name" => "fork/melotron") }
    ].each do |mutation|
      refute valid_event?(preflight, event.merge("workflow_run" => run.merge(mutation))), mutation.inspect
    end
    refute valid_event?(preflight, event.merge("action" => "requested"))
    refute valid_event?(preflight, event, kind: "push")
  end

  def test_stale_workflow_event_cannot_checkout_old_release_code
    workflow = YAML.safe_load_file(File.join(ROOT, ".github/workflows/release.yml"))
    guard = workflow.fetch("jobs").fetch("release").fetch("steps").find { |step| step["id"] == "current" }.fetch("run")
    Dir.mktmpdir do |dir|
      executable = File.join(dir, "gh")
      File.write(executable, "#!/bin/sh\nprintf '%s\\n' \"$FAKE_HEAD\"\n")
      File.chmod(0o700, executable)
      output = File.join(dir, "output")
      env = { "PATH" => "#{dir}:#{ENV.fetch('PATH')}", "GITHUB_REPOSITORY" => "owner/melotron",
        "GITHUB_OUTPUT" => output, "VALIDATED_SHA" => SHA, "FAKE_HEAD" => "b" * 40 }
      _, _, status = Open3.capture3(env, "bash", "-ec", guard)
      assert status.success?
      refute File.exist?(output), "Old successful CI must not run old release.rb"
      env["FAKE_HEAD"] = SHA
      _, _, status = Open3.capture3(env, "bash", "-ec", guard)
      assert status.success?
      assert_equal "eligible=true\n", File.read(output)
    end
  end

  def test_workflows_keep_validation_read_only_and_release_uncancellable
    ci = YAML.safe_load_file(File.join(ROOT, ".github/workflows/ci.yml"))
    release = YAML.safe_load_file(File.join(ROOT, ".github/workflows/release.yml"))
    assert_equal %w[docker rails], ci.fetch("jobs").keys.sort
    assert_equal "read", ci.fetch("permissions").fetch("contents")
    assert_includes ci.fetch("concurrency").fetch("group"), "github.run_attempt == 1"
    assert_includes ci.fetch("concurrency").fetch("group"), "github.run_id"
    assert_includes ci.fetch("concurrency").fetch("cancel-in-progress"), "github.event_name == 'push'"

    publisher = release.fetch("jobs").fetch("release")
    assert_equal "max", publisher.fetch("concurrency").fetch("queue")
    assert_equal false, publisher.fetch("concurrency").fetch("cancel-in-progress")
    assert_equal "write", publisher.fetch("permissions").fetch("contents")
    checkout = publisher.fetch("steps").find { |step| step.fetch("uses", "").start_with?("actions/checkout@") }
    assert_equal "${{ github.event.workflow_run.head_sha }}", checkout.fetch("with").fetch("ref")
    assert_equal false, checkout.fetch("with").fetch("persist-credentials")
    assert_equal "steps.current.outputs.eligible == 'true'", checkout.fetch("if")
  end

  private

  def valid_event?(preflight, event, kind: "workflow_run")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "event.json")
      File.write(path, JSON.dump(event))
      env = { "GITHUB_EVENT_PATH" => path, "GITHUB_EVENT_NAME" => kind,
        "GITHUB_REPOSITORY" => "owner/melotron", "GITHUB_REPOSITORY_ID" => "123" }
      _, _, status = Open3.capture3(env, "bash", "-ec", preflight)
      status.success?
    end
  end
end
