namespace :melotron do
  desc "Indexa la biblioteca configurada en MELOTRON_MEDIA_SOURCE"
  task scan: :environment do
    puts "#{LibraryScan.new.call} archivos indexados."
  rescue LibraryScan::Busy, MediaSource::Unavailable => error
    abort error.message
  end

  desc "Vincula las películas locales con los datasets de IMDb para uso personal"
  task :imdb, [:directory] => :environment do |_task, arguments|
    count = ImdbCatalog.new.refresh(directory: arguments[:directory])
    puts "#{count} películas vinculadas con IMDb."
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
    puts "#{count} películas con fuentes actualizadas."
  rescue WikidataFilmSources::Unavailable => error
    abort error.message
  end
end
