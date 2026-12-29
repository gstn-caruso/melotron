namespace :melotron do
  desc "Indexa la biblioteca configurada en MELOTRON_MEDIA_SOURCE"
  task :scan, [:mode] => :environment do |_task, arguments|
    abort "Usá inventory o full." unless [nil, "inventory", "full"].include?(arguments[:mode])

    source = MediaSource.new
    run = LibraryRefreshRun.request!(source, enrich: arguments[:mode] != "inventory").perform(source)
    result = run.result
    puts "#{result.fetch("indexed")} archivos indexados." if result.key?("indexed")
    puts "#{result.fetch("probed")} archivos con metadatos técnicos actualizados." if result.key?("probed")
    puts "#{result.fetch("posters")} pósters comerciales incorporados." if result.key?("posters")
    labels = { "films" => "películas", "series" => "series", "music" => "fichas de música" }
    result.fetch("metadata", {}).each do |kind, details|
      puts "#{details.fetch("updated")} #{labels.fetch(kind)} con etiquetas o créditos actualizados."
    end
    abort run.error_message if run.failed?
  rescue LibraryScan::Busy, MediaSource::Unavailable => error
    abort error.message
  end

  desc "Importa etiquetas y créditos para películas, series y música (films, series o music)"
  task :metadata, [:kind, :force] => :environment do |_task, arguments|
    kinds = arguments[:kind] ? [arguments[:kind]] : CatalogMetadataImport::KINDS
    abort "Usá films, series o music." unless (kinds - CatalogMetadataImport::KINDS).empty?

    labels = { "films" => "películas", "series" => "series", "music" => "fichas de música" }
    errors = kinds.flat_map do |kind|
      result = CatalogMetadataImport.new.refresh(kind, force: arguments[:force] == "force")
      puts "#{result.fetch(:updated)} #{labels.fetch(kind)} con etiquetas o créditos actualizados."
      result.fetch(:errors)
    end
    abort errors.join("\n") if errors.any?
  end

  desc "Importa los pósters comerciales de los títulos ya indexados"
  task posters: :environment do
    puts "#{CommercialPosters.new.import} pósters comerciales incorporados."
  end

  desc "Vincula y enriquece títulos con IMDb (uso personal): directorio, modo apply/dry-run y límite opcional"
  task :imdb, [:directory, :mode, :limit] => :environment do |_task, arguments|
    mode = arguments[:mode].presence || "apply"
    raise ArgumentError, "El modo debe ser apply o dry-run." unless %w[apply dry-run].include?(mode)

    limit = Integer(arguments[:limit], 10) if arguments[:limit].present?
    catalog = ImdbCatalog.new
    count = catalog.refresh(directory: arguments[:directory], dry_run: mode == "dry-run", limit: limit)
    labels = { "movie" => "Películas", "series" => "Series", "episode" => "Episodios" }
    catalog.coverage.each do |kind, stats|
      puts "#{labels.fetch(kind)}: #{stats[:matched]}/#{stats[:total]} coincidencias; #{stats[:genres]} géneros, #{stats[:runtimes]} duraciones, #{stats[:ratings]} puntajes, #{stats[:votes]} conteos de votos."
    end
    puts mode == "dry-run" ? "#{count} títulos podrían vincularse con IMDb. No se guardaron cambios." : "#{count} títulos vinculados con IMDb."
  rescue ImdbCatalog::Unavailable, ArgumentError => error
    abort error.message
  end

  desc "Importa sinopsis de Wikipedia en castellano e inglés para las películas locales"
  task synopses: :environment do
    count = WikipediaFilmSynopses.new.import
    puts "#{count} películas con sinopsis importadas o actualizadas."
  rescue WikipediaFilmSynopses::Unavailable => error
    abort error.message
  end

  desc "Importa fichas y valoraciones de Rotten Tomatoes y Letterboxd registradas en Wikidata"
  task film_sources: :environment do
    count = WikidataFilmSources.new.refresh
    puts "#{count} títulos con fuentes actualizadas."
  rescue WikidataFilmSources::Unavailable => error
    abort error.message
  end
end
