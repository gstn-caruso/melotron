namespace :melotron do
  desc "Valida o aplica un manifiesto local revisado de temas de Inicio (plan por defecto)"
  task :home_themes, [:manifest, :mode] => :environment do |_, args|
    path = args[:manifest]
    mode = args[:mode].presence || "plan"
    raise ArgumentError, "Usá plan o apply" unless %w[plan apply].include?(mode)
    raise ArgumentError, "Manifiesto inválido" unless path.present? && File.file?(path) && File.size(path).between?(1, 256.kilobytes)
    source = MediaSource.new
    raise ArgumentError, "Biblioteca sin configurar" unless source.configured?

    rows = JSON.parse(File.binread(path, 256.kilobytes + 1))
    puts HomeThemeImport.new(source, rows).call(apply: mode == "apply").to_json
  end
end
