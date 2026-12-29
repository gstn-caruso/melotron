require "json"
require "open3"
require "tmpdir"
require "digest"
require "tempfile"

module Release
  TAG = /\Av(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z/
  SHA = /\A[0-9a-f]{40}\z/
  BREAKING_SUBJECT = /\A[a-z]+(?:\([^\n)]+\))?!: /
  BREAKING_FOOTER = /^BREAKING[ -]CHANGE:[ \t]+\S/
  FEATURE_SUBJECT = /\Afeat(?:\([^\n)]+\))?: /
  DOCKERFILE = "Dockerfile.yml"
  Error = Class.new(StandardError)

  class History
    def git(*arguments)
      output, status = Open3.capture2("git", *arguments)
      raise Error, "Falló git #{arguments.join(' ')}." unless status.success?

      output
    end

    def commit = git("rev-parse", "HEAD").strip

    def tags(*arguments)
      git("tag", "--list", "--sort=-version:refname", *arguments).lines(chomp: true).grep(TAG)
    end

    def tag_commit(tag)
      git("rev-parse", "#{tag}^{commit}").strip
    end

    def range(tag)
      tag ? "#{tag}..HEAD" : "HEAD"
    end

    def messages_since(tag)
      git("log", "-z", "--format=%B", range(tag)).split("\0")
    end

    def main_commits_since(tag)
      git("rev-list", "--first-parent", range(tag)).lines(chomp: true)
    end

    def notes_for_entire_history
      git("log", "--format=- %s (%h)", "HEAD")
    end

    def verify_asset!
      expected = Digest::SHA256.hexdigest(git("show", "HEAD:#{DOCKERFILE}"))
      raise Error, "#{DOCKERFILE} no coincide con el commit validado." unless Digest::SHA256.file(DOCKERFILE).hexdigest == expected
    end
  end

  # The GitHub boundary uses the workflow's token and fixed repo-relative
  # endpoints. All arguments are passed as argv, not interpolated into a shell.
  class Hosting
    def main_head
      api("repos/{owner}/{repo}/git/ref/heads/main").fetch("object").fetch("sha")
    end

    def tag_commit(tag)
      ref = api("repos/{owner}/{repo}/git/ref/tags/#{tag}", missing: true)
      return unless ref

      object = ref.fetch("object")
      # Annotated tags point at tag objects. Resolve safely to the commit.
      10.times do
        return object.fetch("sha") if object.fetch("type") == "commit"
        raise Error, "El tag #{tag} no identifica un commit." unless object.fetch("type") == "tag"

        object = api("repos/{owner}/{repo}/git/tags/#{object.fetch('sha')}").fetch("object")
      end
      raise Error, "No se pudo resolver el tag #{tag}."
    end

    def merged_pull_request_title(commit)
      api("repos/{owner}/{repo}/commits/#{commit}/pulls").find do |candidate|
        candidate["merged_at"] && candidate["merge_commit_sha"] == commit &&
          candidate.dig("base", "ref") == "main"
      end&.fetch("title")
    end

    def release(tag)
      output, error, status = Open3.capture3("gh", "release", "view", tag, "--json", "isDraft,targetCommitish,assets")
      return JSON.parse(output) if status.success?
      return if error.strip == "release not found" || error.include?("(HTTP 404)")

      raise Error, "No se pudo verificar la release #{tag}."
    end

    def reserve_tag(tag, commit)
      command("api", "--method", "POST", "repos/{owner}/{repo}/git/refs", "-f", "ref=refs/tags/#{tag}", "-f", "sha=#{commit}")
    end

    def create_draft(tag, commit, notes_start_tag, notes: nil)
      arguments = ["release", "create", tag, "--verify-tag", "--draft", "--target", commit, "--title", tag]
      if notes_start_tag
        command(*arguments, "--generate-notes", "--notes-start-tag", notes_start_tag)
      else
        # No public release yet: don't let GitHub infer a previous reserved tag.
        Tempfile.create("melotron-release-notes") do |file|
          file.write(notes)
          file.flush
          command(*arguments, "--notes-file", file.path)
        end
      end
    end

    def upload_asset(tag)
      command("release", "upload", tag, DOCKERFILE)
    end

    def verify_asset!(tag)
      Dir.mktmpdir("melotron-release") do |directory|
        command("release", "download", tag, "--pattern", DOCKERFILE, "--dir", directory)
        unless Digest::SHA256.file(File.join(directory, DOCKERFILE)).hexdigest == Digest::SHA256.file(DOCKERFILE).hexdigest
          raise Error, "El asset de #{tag} no coincide con el Dockerfile validado."
        end
      end
    end

    def publish(tag)
      command("release", "edit", tag, "--verify-tag", "--draft=false")
    end

    private

    def api(endpoint, missing: false)
      output, error, status = Open3.capture3("gh", "api", endpoint)
      return JSON.parse(output) if status.success?
      return if missing && error.include?("(HTTP 404)")

      raise Error, "No se pudo consultar #{endpoint}."
    end

    def command(*arguments)
      raise Error, "Falló gh #{arguments.first(2).join(' ')}." unless system("gh", *arguments)
    end
  end

  class Publisher
    def initialize(history: History.new, hosting: Hosting.new, output: $stdout)
      @history = history
      @hosting = hosting
      @output = output
    end

    def run(expected_commit)
      commit = @history.commit
      raise Error, "El checkout no coincide con la CI validada." unless SHA.match?(expected_commit) && expected_commit == commit
      return obsolete(commit) unless @hosting.main_head == commit

      @history.verify_asset!
      at_head = @history.tags("--points-at", commit)
      raise Error, "Más de un tag SemVer apunta al commit." if at_head.size > 1

      existing_tag = at_head.first
      version_floor, notes_start_tag = previous_releases(commit, at_head)
      tag = existing_tag || next_tag(version_floor)
      if !existing_tag && @history.tags.include?(tag)
        raise Error, "El tag #{tag} ya apunta a otro commit."
      end

      remote_commit = @hosting.tag_commit(tag)
      raise Error, "El tag #{tag} ya apunta a otro commit." if remote_commit && remote_commit != commit
      raise Error, "El tag local #{tag} no existe en GitHub." if existing_tag && !remote_commit

      release = @hosting.release(tag)
      verify_release!(release, tag, commit, remote_commit) if release

      # Recheck the moving main ref after gathering versioning and remote state.
      # After the first write, finish this exact release without cancellation:
      # a concurrent push does not invalidate its already successful CI.
      return obsolete(commit) unless @hosting.main_head == commit

      unless remote_commit
        @hosting.reserve_tag(tag, commit)
      end
      verify_tag!(tag, commit)

      unless release
        notes = @history.notes_for_entire_history unless notes_start_tag
        @hosting.create_draft(tag, commit, notes_start_tag, notes: notes)
        release = @hosting.release(tag)
        raise Error, "No se encontró el draft creado para #{tag}." unless release
        verify_release!(release, tag, commit, commit)
      end

      unless release.fetch("assets").any? { |asset| asset.fetch("name") == DOCKERFILE }
        @hosting.upload_asset(tag)
      end
      @hosting.verify_asset!(tag)
      verify_tag!(tag, commit)
      @hosting.publish(tag) if release.fetch("isDraft")

      published = @hosting.release(tag)
      unless published && !published.fetch("isDraft") && published.fetch("assets").any? { |asset| asset.fetch("name") == DOCKERFILE }
        raise Error, "La release #{tag} no quedó publicada con su asset."
      end
      verify_tag!(tag, commit)
      @output.puts "Release #{tag} disponible para #{commit}."
      tag
    end

    private

    def obsolete(commit)
      @output.puts "CI de #{commit} superada por otro push; se omite la publicación."
      nil
    end

    # A reserved version must never be reused for another SHA. It advances
    # the SemVer floor, but only a public release can delimit the public notes.
    # Verify every reachable anchor we consider, including unpublished drafts.
    def previous_releases(commit, at_head)
      candidates = @history.tags("--merged", commit) - at_head
      published = candidates.find do |tag|
        tagged_commit = @history.tag_commit(tag)
        verify_tag!(tag, tagged_commit)
        release = @hosting.release(tag)
        next false unless release

        verify_release!(release, tag, tagged_commit, tagged_commit)
        !release.fetch("isDraft") && release.fetch("assets").any? { |asset| asset.fetch("name") == DOCKERFILE }
      end
      [candidates.first, published]
    end

    def verify_tag!(tag, commit)
      raise Error, "El tag #{tag} no coincide con #{commit}." unless @hosting.tag_commit(tag) == commit
    end

    def verify_release!(release, tag, commit, remote_commit)
      # GitHub ignores targetCommitish when the tag already exists; the exact
      # tag is the authority for a published release. A tagless previous draft
      # is recoverable only when it explicitly identifies the same SHA.
      target = release.fetch("targetCommitish")
      if release.fetch("isDraft")
        unless target == commit || (remote_commit == commit && target == "main")
          raise Error, "El draft #{tag} apunta a otro commit."
        end
      elsif remote_commit != commit
        raise Error, "La release #{tag} no tiene el tag esperado."
      end
    end

    def next_tag(previous_tag)
      major, minor, patch = TAG.match(previous_tag || "v0.0.0").captures.map(&:to_i)
      messages = @history.messages_since(previous_tag)
      messages.concat(@history.main_commits_since(previous_tag).filter_map { |commit| @hosting.merged_pull_request_title(commit) })
      subjects = messages.map { |message| message.lines.first.to_s }

      if subjects.any? { |subject| BREAKING_SUBJECT.match?(subject) } ||
          messages.any? { |message| BREAKING_FOOTER.match?(message) }
        "v#{major + 1}.0.0"
      elsif subjects.any? { |subject| FEATURE_SUBJECT.match?(subject) }
        "v#{major}.#{minor + 1}.0"
      else
        "v#{major}.#{minor}.#{patch + 1}"
      end
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    Release::Publisher.new.run(ARGV.fetch(0))
  rescue Release::Error => error
    abort error.message
  end
end
