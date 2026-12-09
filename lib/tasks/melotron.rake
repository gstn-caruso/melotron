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
end
