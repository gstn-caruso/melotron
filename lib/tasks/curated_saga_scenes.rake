namespace :melotron do
  desc "Valida o publica escenas de saga revisadas por la persona, sin Sol"
  task :curated_saga_scenes, [:manifest, :mode] => :environment do |_, args|
    path = args[:manifest]
    mode = args[:mode].presence || "plan"
    raise ArgumentError, "Usá plan o apply" unless %w[plan apply].include?(mode)
    raise ArgumentError, "Manifiesto inválido" unless path.present? && File.file?(path) && File.size(path).between?(1, 32.kilobytes)

    source = MediaSource.new
    raise ArgumentError, "Biblioteca sin configurar" unless source.configured?
    rows = JSON.parse(File.binread(path, 32.kilobytes + 1))
    raise ArgumentError, "Manifiesto inválido" unless rows.is_a?(Array) && rows.size.between?(1, CuratedSagaScene::MAX_ROWS)

    scenes = rows.map do |row|
      raise ArgumentError, "Fila inválida" unless row.is_a?(Hash) && row["source_key"] == source.key && row["saga_id"].is_a?(Integer)

      saga = CatalogSaga.in_source_key(source.key).find(row["saga_id"])
      scene = CuratedSagaScene.new(saga)
      raise ArgumentError, "Identidad o escena inválida" unless scene.current?(row)

      [scene, row]
    end
    raise ArgumentError, "Saga duplicada" unless rows.map { |row| row["saga_id"] }.uniq.size == rows.size

    scenes.each { |scene, row| scene.write(row) } if mode == "apply"
    puts({ reviewed: scenes.size, applied: mode == "apply" }.to_json)
  end
end
