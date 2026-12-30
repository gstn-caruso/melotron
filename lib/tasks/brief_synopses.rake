namespace :melotron do
  desc "Prepara sinopsis breves locales persistidas (plan o apply acotado)"
  task :brief_synopses, [:mode, :limit] => :environment do |_, args|
    mode = args[:mode].presence || "plan"
    raise ArgumentError, "Usá plan o apply" unless %w[plan apply].include?(mode)
    source = MediaSource.new
    raise ArgumentError, "Biblioteca sin configurar" unless source.configured?

    puts BriefSynopsisBackfill.new(source).call(apply: mode == "apply", limit: Integer(args[:limit].presence || BriefSynopsisBackfill::MAX_BATCH)).to_json
  end
end
