namespace :melotron do
  desc "Prepara miniaturas locales de una temporada o extras (ID de serie, sección, límite de 1 a 20)"
  task :episode_thumbnails, [:series_id, :season, :limit] => :environment do |_task, args|
    id = Integer(args[:series_id].to_s, 10)
    limit = args[:limit].present? ? Integer(args[:limit], 10) : EpisodeThumbnailPrewarm::DEFAULT_LIMIT
    raise ArgumentError, "ID de serie inválido." unless id.positive?

    result = EpisodeThumbnailPrewarm.new.call(series_id: id, season: args[:season].to_s, limit: limit)
    puts "Miniaturas: #{result.cached} existentes, #{result.generated} creadas, #{result.failed} fallidas, #{result.remaining} pendientes."
  rescue ArgumentError, ActiveRecord::RecordNotFound => error
    abort error.is_a?(ActiveRecord::RecordNotFound) ? "Serie inválida." : error.message
  end

  desc "Prepara primer fotograma de los extras de una saga (ID de saga, límite de 1 a 20)"
  task :extra_thumbnails, [:saga_id, :limit] => :environment do |_task, args|
    id = Integer(args[:saga_id].to_s, 10)
    limit = args[:limit].present? ? Integer(args[:limit], 10) : 12
    raise ArgumentError, "ID de saga inválido." unless id.positive?

    result = ExtraThumbnailPrewarm.new.call(saga_id: id, limit: limit)
    puts "Miniaturas: #{result.cached} existentes, #{result.generated} creadas, #{result.failed} fallidas, #{result.remaining} pendientes."
  rescue ArgumentError, ActiveRecord::RecordNotFound => error
    abort error.is_a?(ActiveRecord::RecordNotFound) ? "Saga inválida." : error.message
  end

  desc "Reporta videos sin previsualización; modo plan (por defecto), apply o backfill finito de episodios con límite 1 a 20"
  task :video_previews, [:mode, :limit, :series_id] => :environment do |_task, args|
    mode = args[:mode].presence || "plan"
    raise ArgumentError, "Modo plan, apply o backfill." unless %w[plan apply backfill].include?(mode)
    limit = args[:limit].present? ? Integer(args[:limit], 10) : VideoPreviewRequests::MAX_APPLY
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?

    series_id = Integer(args[:series_id], 10) if args[:series_id].present?
    raise ArgumentError, "Serie inválida." if series_id && !series_id.positive?
    if mode == "backfill"
      if series_id && !MediaCollection.in_source_key(source.key).where(kind: "series", id: series_id).exists?
        raise ArgumentError, "Serie inválida."
      end
      started = VideoPreviewRequests.start_episode_backfill(source.key, limit: limit, series_id: series_id)
      puts(started ? "Backfill de episodios iniciado en segundo plano." : "No se inició otro backfill: ya existe uno o no hay episodios.")
      next
    end
    result = VideoPreviewRequests.report(source.key, apply: mode == "apply", limit: limit, series_id: series_id)
    puts "Sin previsualización: #{result[:missing].map { |kind, count| "#{kind}=#{count}" }.join(", ")}."
    puts "Encoladas: #{result[:queued]}; ya pendientes: #{result[:pending]}; fallos al encolar: #{result[:enqueue_failures]}."
  rescue ArgumentError => error
    abort error.message
  end

  desc "Detecta sagas sobre el catálogo persistido por lotes; no recorre el NAS"
  task :sagas, [:limit, :after] => :environment do |_task, args|
    limit = args[:limit].present? ? Integer(args[:limit], 10) : 20
    abort "Límite entre 1 y 100." unless (1..100).cover?(limit)
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?
    next_root = CatalogSagaDiscovery.new(source.key).scan(limit: limit, after: args[:after])
    puts "Detección de sagas completada."
    puts "Continuar después de: #{next_root}" if next_root
  rescue ArgumentError => error
    abort error.message
  end

  desc "Inspecciona franquicias persistidas (preview, límite, cursor) o solicita backfill sin redactar (apply)"
  task :saga_relationships, [:mode, :limit, :after] => :environment do |_task, args|
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?
    case args[:mode]
    when nil, "preview"
      result = CatalogSagaRelationshipDiscovery.new(source.key).preview(limit: Integer(args[:limit] || "50", 10), after: args[:after])
      puts "Inspeccionadas: #{result.fetch(:inspected)}. Candidatas con evidencia: #{result.fetch(:candidates)}. Grupos candidatos en la página: #{result.fetch(:candidate_groups)}. Identidades IMDb elegibles: #{result.fetch(:eligible_imdb)}."
      puts "Continuar después de: #{result[:next_cursor]}" if result[:next_cursor]
    when "enrich"
      result = CatalogSagaFranchiseImport.new(source).call(limit: Integer(args[:limit] || "20", 10), after: args[:after])
      puts "IDs consultados: #{result.fetch(:queried)}. Obras con evidencia: #{result.fetch(:confirmed)}. Sin redacción automática."
      puts "Continuar después de: #{result[:next_cursor]}" if result[:next_cursor]
    when "apply"
      abort "Apply no admite límite ni cursor." if args[:limit].present? || args[:after].present?
      DiscoverCatalogSagaRelationshipsJob.perform_later(source.key)
      puts "Detección de pertenencias encolada, sin redacción automática."
    else
      abort "Usá preview, apply o enrich."
    end
  rescue ArgumentError, CatalogMetadataClient::Unavailable => error
    abort error.message
  end

  desc "Confirma expresamente una raíz de franquicia en el catálogo (sin mover archivos)"
  task :saga_confirm_folder, [:root] => :environment do |_task, args|
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?
    saga = CatalogSagaDiscovery.new(source.key).confirm_folder(args[:root])
    puts "Saga #{saga.id}: #{saga.display_title}"
  rescue ArgumentError => error
    abort error.message
  end

  desc "Solicita regeneración de una saga guardada sin recorrer el NAS"
  task :saga_regenerate, [:id] => :environment do |_task, args|
    saga = CatalogSaga.in_source_key(MediaSource.new.key).find(Integer(args[:id], 10))
    saga.request_generation!(force: true)
    puts "#{saga.display_title}: #{saga.reload.generation_state}"
  rescue ArgumentError, ActiveRecord::RecordNotFound
    abort "Saga inválida."
  end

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

  desc "Enriquece el catálogo incrementalmente, una consulta secuencial por vez; límite de obras, peticiones totales y minutos"
  task :enrich_catalog, [:limit, :requests, :minutes, :identities, :scope] => :environment do |_task, args|
    abort "Usá discover o vacío." unless [nil, "", "discover"].include?(args[:identities])
    abort "Usá music o vacío." unless [nil, "", "music"].include?(args[:scope])
    result = DailyCatalogEnrichment.new.call(limit: args[:limit].present? ? Integer(args[:limit], 10) : nil,
      requests: args[:requests].present? ? Integer(args[:requests], 10) : nil,
      seconds: args[:minutes].present? ? Integer(args[:minutes], 10) * 60 : 10.minutes.to_i,
      discover_identities: args[:identities] == "discover", music_only: args[:scope] == "music")
    puts result.to_json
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
