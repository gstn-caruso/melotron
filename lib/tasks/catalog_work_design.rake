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
    design = CatalogWorkDesign.find_by(source_key: source.key, reference: reference, locale: locale)
    abort "Falló el encolado. No se reintenta automáticamente." if token && design&.request_token == token && design.generation_error == "enqueue"
    puts(token ? "Diseño solicitado." : "Sin cambios o solicitud existente. No se solicitó generación.")
  end
  desc "Retira (no reintenta) una solicitud de tapa vencida tras verificar que no hay worker ni turno de Sol activo"
  task :work_design_retire, [:reference, :locale, :token] => :environment do |_task, args|
    abort "Verificá primero que no haya claim, worker o turno de Sol activo para este token." unless ENV["MELOTRON_WORK_DESIGN_TURN_STOPPED"] == "1"
    source = MediaSource.new
    abort "Biblioteca no configurada." unless source.configured?
    design = CatalogWorkDesign.find_by(source_key: source.key, reference: args[:reference], locale: args[:locale])
    abort "Solicitud no vencida, token incorrecto o diseño inexistente." unless design&.retire_stale_request(args[:token], verified_stopped: true)
    puts "Solicitud retirada; no se encoló ninguna generación."
  end

end
