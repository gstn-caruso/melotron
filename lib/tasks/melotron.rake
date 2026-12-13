namespace :melotron do
  desc "Indexa la biblioteca configurada en MELOTRON_MEDIA_SOURCE"
  task scan: :environment do
    source = MediaSource.new
    puts "#{LibraryScan.new(source).call} archivos indexados."
    puts "#{MediaProbe.new(source).refresh} archivos con metadatos técnicos actualizados."
    puts "#{CommercialPosters.new(source).import} pósters comerciales incorporados."
    Rake::Task["melotron:metadata"].invoke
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

  desc "Vincula las películas, series y episodios con los datasets de IMDb para uso personal"
  task :imdb, [:directory] => :environment do |_task, arguments|
    count = ImdbCatalog.new.refresh(directory: arguments[:directory])
    puts "#{count} títulos vinculados con IMDb."
  rescue ImdbCatalog::Unavailable => error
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
