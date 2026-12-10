require "json"
require "open3"

RELEASE_TAG = /\Av(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z/
BREAKING_SUBJECT = /\A[a-z]+(?:\([^\n)]+\))?!: /
BREAKING_FOOTER = /^BREAKING[ -]CHANGE:[ \t]+\S/
FEATURE_SUBJECT = /\Afeat(?:\([^\n)]+\))?: /
DOCKERFILE = "Dockerfile.yml"

def git(*arguments)
  output, status = Open3.capture2("git", *arguments)
  abort "Falló git #{arguments.join(' ')}." unless status.success?
  output
end

def release_tags(*arguments)
  git("tag", "--list", "--sort=-version:refname", *arguments).lines(chomp: true).grep(RELEASE_TAG)
end

def merged_pull_request_title(commit)
  endpoint = "repos/{owner}/{repo}/commits/#{commit}/pulls"
  output, status = Open3.capture2("gh", "api", endpoint)
  abort "No se pudo consultar el pull request de #{commit}." unless status.success?

  pull_request = JSON.parse(output).find do |candidate|
    candidate["merged_at"] && candidate["merge_commit_sha"] == commit &&
      candidate.dig("base", "ref") == "main"
  end
  pull_request&.fetch("title")
end

def next_tag(previous_tag, messages)
  major, minor, patch = RELEASE_TAG.match(previous_tag).captures.map(&:to_i)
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

previous_commit = ARGV.fetch(0)
commit = git("rev-parse", "HEAD").strip
existing_tag = release_tags("--points-at", commit).first
previous_tag = release_tags("--merged", previous_commit).first
tag = existing_tag

unless tag
  messages = git("log", "-z", "--format=%B", "#{previous_commit}..#{commit}").split("\0")
  pull_request_title = merged_pull_request_title(commit)
  messages << pull_request_title if pull_request_title
  tag = next_tag(previous_tag || "v0.0.0", messages)
end

if !existing_tag && release_tags.include?(tag)
  abort "El tag #{tag} ya apunta a otro commit. Revisá el orden de las releases en main."
end

details, status = Open3.capture2("gh", "release", "view", tag,
  "--json", "isDraft,targetCommitish,assets", err: File::NULL)

if status.success?
  release = JSON.parse(details)
  unless existing_tag || (release.fetch("isDraft") && release.fetch("targetCommitish") == commit)
    abort "La release #{tag} ya existe para otro commit."
  end

  unless release.fetch("assets").any? { |asset| asset.fetch("name") == DOCKERFILE }
    system("gh", "release", "upload", tag, DOCKERFILE, exception: true)
  end
  if release.fetch("isDraft")
    system("gh", "release", "edit", tag, "--draft=false", exception: true)
  end
  puts "Release #{tag} disponible para #{commit}."
else
  arguments = ["gh", "release", "create", tag, DOCKERFILE, "--target", commit,
    "--title", tag, "--generate-notes"]
  arguments.concat(["--notes-start-tag", previous_tag]) if previous_tag
  system(*arguments, exception: true)
end
