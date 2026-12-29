namespace :melotron do
  desc "Solicita una tapa de un piloto explícito (referencia item:/collection:/saga:, idioma es/en)"
  task :work_design, [:reference, :locale, :mode] => :environment do |_task, args|
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?
    reference = args[:reference].to_s
    locale = args[:locale].presence || "es"
    abort "Referencia o idioma fuera del piloto." unless CatalogWorkDesign.pilot.include?(reference) && CatalogWorkDesignInput::LOCALES.include?(locale)
    entry = CatalogWorkDesignInput.resolve(source.key, reference)
    abort "Obra no disponible." unless entry
    abort "Sol no habilitado. No se solicitó generación." unless CatalogWorkDesignModel.new.enabled?
    abort "Modo inválido (retry sólo para reintento explícito)." if args[:mode].present? && args[:mode] != "retry"
    token = CatalogWorkDesign.request(entry, locale: locale, retry_failed: args[:mode] == "retry")
    puts(token ? "Diseño solicitado." : "Sin cambios o solicitud existente. No se solicitó generación.")
  end
end
