namespace :melotron do
  desc "Prepara paletas de pósters locales ya existentes (plan o apply acotado)"
  task :poster_palettes, [:mode, :limit] => :environment do |_, args|
    mode = args[:mode].presence || "plan"
    raise ArgumentError, "Usá plan o apply" unless %w[plan apply].include?(mode)

    source = MediaSource.new
    raise ArgumentError, "Biblioteca sin configurar" unless source.configured?

    result = PosterPaletteBackfill.new(source).call(apply: mode == "apply", limit: Integer(args[:limit].presence || PosterPaletteBackfill::MAX_BATCH))
    puts result.to_json
  end
end
