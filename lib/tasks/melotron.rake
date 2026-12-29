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

  desc "Mide cobertura de metadatos del catálogo local sin consultar proveedores"
  task metadata_coverage: :environment do
    CatalogMetadataCoverage.new.print_to($stdout)
  end

  desc "Importa etiquetas y créditos (films, series o music; force opcional; límite de pendientes por tipo)"
  task :metadata, [:kind, :force, :limit, :after] => :environment do |_task, arguments|
    kinds = arguments[:kind] ? [arguments[:kind]] : CatalogMetadataImport::KINDS
    abort "Usá films, series o music." unless (kinds - CatalogMetadataImport::KINDS).empty?
    abort "El segundo argumento debe ser force o estar vacío." unless [nil, "", "force"].include?(arguments[:force])
    limit = Integer(arguments[:limit], 10) if arguments[:limit].present?
    abort "Indicá un tipo cuando usás una continuación." if arguments[:after].present? && arguments[:kind].blank?
    coverage = CatalogMetadataCoverage.new
    puts "Cobertura antes:"
    coverage.print_to($stdout)
    errors = kinds.flat_map do |kind|
      result = CatalogMetadataImport.new.refresh(kind, force: arguments[:force] == "force", limit: limit, after: arguments[:after].presence)
      puts "#{result.fetch(:updated)} fichas de #{kind} con etiquetas o créditos actualizados."
      if (cursor = result[:next_cursor])
        puts "Continuar: bin/rails 'melotron:metadata[#{kind},,#{limit},#{cursor}]'"
      end
      result.fetch(:errors)
    end
    puts "Cobertura después:"
    coverage.print_to($stdout)
    abort errors.join("\n") if errors.any?
  rescue ArgumentError => error
    abort error.message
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
    coverage = CatalogMetadataCoverage.new
    puts "Cobertura antes:"
    coverage.print_to($stdout)
    count = catalog.refresh(directory: arguments[:directory], dry_run: mode == "dry-run", limit: limit)
    labels = { "movie" => "Películas", "series" => "Series", "episode" => "Episodios" }
    catalog.coverage.each do |kind, stats|
      puts "#{labels.fetch(kind)}: #{stats[:matched]}/#{stats[:total]} coincidencias; #{stats[:genres]} géneros, #{stats[:runtimes]} duraciones, #{stats[:ratings]} puntajes, #{stats[:votes]} conteos de votos."
    end
    puts "Cobertura persistida después:"
    coverage.print_to($stdout)
    puts mode == "dry-run" ? "#{count} títulos podrían vincularse con IMDb. No se guardaron cambios." : "#{count} títulos vinculados con IMDb."
  rescue ImdbCatalog::Unavailable, ArgumentError => error
    abort error.message
  end

  desc "Informa películas y series pendientes, motivos y candidatos del dataset IMDb local (sin modificar datos)"
  task :imdb_review, [:directory] => :environment do |_task, arguments|
    abort "Indicá el directorio del dataset IMDb." if arguments[:directory].blank?

    catalog = ImdbCatalog.new
    catalog.refresh(directory: arguments[:directory], dry_run: true)
    puts JSON.pretty_generate(catalog.pending)
  rescue ImdbCatalog::Unavailable, ArgumentError, SystemCallError, Zlib::Error => error
    abort error.message
  end

  desc "Confirma o descarta un ID IMDb verificado (directorio, movie/series, ID local, ID IMDb, confirm/reject)"
  task :imdb_decide, [:directory, :kind, :local_id, :imdb_id, :action] => :environment do |_task, arguments|
    id = Integer(arguments[:local_id].to_s, 10)
    raise ArgumentError, "ID local inválido." unless id.positive?

    choice = ImdbMatchReview.new.decide(directory: arguments[:directory], kind: arguments[:kind], local_id: id,
      imdb_id: arguments[:imdb_id], action: arguments[:action])
    puts "#{arguments[:kind]} #{id}: #{choice.imdb_id} #{choice.status}."
  rescue ImdbCatalog::Unavailable, ArgumentError, ActiveRecord::RecordNotFound, SystemCallError, Zlib::Error => error
    abort error.message
  end

  desc "Importa sinopsis de Wikipedia en castellano e inglés para las películas locales"
  task synopses: :environment do
    coverage = CatalogMetadataCoverage.new
    puts "Cobertura antes:"
    coverage.print_to($stdout)
    count = WikipediaFilmSynopses.new.import
    puts "Cobertura después:"
    coverage.print_to($stdout)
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
