# Perfiles públicos de dirección y actuación

Inicio ordena Dirección por cantidad de películas visibles con créditos Wikidata efectivos; Actuación cuenta películas y series raíz visibles (no episodios). Cada sección selecciona los primeros tres puestos y conserva todos los empates en el tercero. Se agrupa a las personas por QID exacto, no por género, nombre ni personaje, y se cuenta una obra una sola vez por persona y rol. El refresco existente conserva los créditos y las correcciones manuales.

`MELOTRON_PERSON_PROFILES_ENABLED=1` habilita el enriquecimiento convencional de perfiles cuando está habilitado `EnrichCatalogMetadataJob`. No agrega un worker ni un cron. La lista inicial de candidatos intercala Dirección y Actuación por puesto y deduplica identidades compartidas por los dos roles. En cada pasada ordinaria se seleccionan hasta dos perfiles pendientes de esa lista mediante una rotación por prioridad y QID estable, antes del resto del catálogo. El cursor en el checkpoint existente avanza al intentar un perfil, incluso si la respuesta falla o es incompleta; no cambia sus fechas de evidencia. Las nuevas biografías tienen dos oportunidades por cada una de las otras prioridades, sin bloquear indefinidamente datos pendientes, bajo el mismo lock, plazo, cupo y cooldown de Wikidata. Sólo envía QIDs públicos ya asociados por créditos exactos; no nombres de archivos, perfiles de usuarios, ni historial. No hace llamadas a IA.

La caché de 90 días vive bajo `storage/person-profiles/<QID>`. Conserva descripción breve pública y ciudadanía P27 con QIDs, en español e inglés cuando existan. P18 identifica el archivo en Commons; sólo se acepta una imagen inequívoca con licencia permitida, autor y enlace verificables. La descarga no sigue redirecciones, sólo permite thumbnails HTTPS del host oficial, JPEG/PNG de hasta 2 MiB. Se almacena un WebP local redimensionado con atribución y enlace a la licencia y al archivo original. Licencias desconocidas, datos ausentes o ambiguos no inventan un retrato. Una caída temporal de Commons conserva los datos biográficos ya confirmados; el retrato pendiente se reintenta por separado como máximo una vez por día y respeta el cooldown compartido. Los datos biográficos nuevos se priorizan para no quedar detrás de retratos pendientes. Los archivos de caché se abren por descriptores anclados sin seguir symlinks, y el retrato se entrega sólo si su tamaño, estructura y digest coinciden. Los perfiles y retratos se sirven localmente; no hay peticiones de proveedores al iniciar la página ni al entrar en una ficha. Se muestra un icono si aún no hay retrato.

## Recuperación explícita del rechazo de thumbnails

Commons puede redondear `iiurlwidth=480` a `500px` y servir mediante `thumb.wikimedia.org` además de `upload.wikimedia.org`. Se admiten exclusivamente ambos hosts HTTPS, la ruta Commons con hash MD5 del nombre exacto, ancho 480/500 y formato raster. No se siguen redirecciones ni se aceptan parámetros en el cliente de imágenes, otros hosts o rutas ambiguas.

Para la única recuperación de un perfil biográfico ya confirmado sin retrato por el rechazo anterior, el operador identifica previamente los QIDs afectados que integran los directores destacados compartidos (máximo seis QIDs por operación). En un runner Rails, `DailyCatalogEnrichment.new.call(person_portrait_retry: qids, requests: 18, seconds: 180)` admite 1–6 QIDs explícitos, como máximo 18 solicitudes públicas; no ejecuta ningún otro enriquecimiento ni cambia el cursor/cooldown de otras fuentes. Usa el lock y checkpoint habitual. Solo consulta P18 para recuperar la imagen, conserva la fecha y datos biográficos y registra una marca durable de única recuperación. Los perfiles con retrato, en espera, sin biografía vigente, no destacados o ya recuperados se omiten. Una falla temporal de Commons conserva el intento pendiente según el mecanismo ordinario; nunca se rearma automáticamente la recuperación puntual. No se usa IA.


La recuperación anterior (`thumb-host-v1`) sigue registrada y no se borra al refrescar biografías. Para el rechazo puntual de URLs de Commons que contienen exclusivamente los tres parámetros `utm_source=commons.wikimedia.org`, `utm_campaign=imageinfo` y `utm_content=thumbnail`, el importador elimina esos parámetros antes de la validación estricta y de la descarga. El cliente genérico sigue rechazando cualquier query. El operador puede realizar una única recuperación v2 exclusivamente sobre destacados actuales con v1 y sin retrato ni pendiente:

```ruby
DailyCatalogEnrichment.new.call(
  person_portrait_retry: qids,
  person_portrait_retry_version: CatalogPersonProfile::PORTRAIT_TRACKER_RETRY_VERSION,
  requests: 18, seconds: 180
)
```

Un perfil que no tenía v1, que ya tiene v2, que tiene foto o está pendiente no consume solicitudes en este modo. El marcador durable preserva el límite de una recuperación por versión incluso cuando no hay P18 o la imagen no es reutilizable. No se activa ningún barrido nuevo ni cambia la política de licencias.

Commons también puede elegir el archivo original como miniatura sin escalar. Solo se acepta esa respuesta de `imageinfo` si el nombre, host `upload.wikimedia.org`, ruta original y hash MD5 son exactos; se eliminan exclusivamente `utm_source=commons.wikimedia.org`, `utm_campaign=imageinfo` y `utm_content=thumbnail_unscaled`. Los metadatos de tamaño deben declarar 12 bytes–2 MiB, dimensiones de 1–4096 por eje y hasta 4 millones de píxeles. El cliente separado confirma MIME y tamaño exacto de la respuesta, y el decodificador comprueba además la firma MIME y las dimensiones brutas exactas frente al descriptor, mantiene sus límites reales y reencodifica el raster. No se siguen redirecciones ni se habilita el acceso genérico a originales. CC BY 2.0 se admite únicamente con su URL canónica HTTPS (con o sin barra final), autor y ausencia de restricciones.

Para afectados ya marcados v2 y sin retrato o pendiente, existe una recuperación explícita v3 con los mismos QIDs destacados, presupuesto y límites:

```ruby
DailyCatalogEnrichment.new.call(
  person_portrait_retry: qids,
  person_portrait_retry_version: CatalogPersonProfile::PORTRAIT_UNSCALED_RETRY_VERSION,
  requests: 18, seconds: 180
)
```

No se inicia automáticamente, no se borra ni rearma v1/v2 y no se descarga un original que excede los límites o carece de datos verificables.

## Descripciones y diversidad

Dirección evita ocupar dos lugares con exactamente el mismo conjunto de películas dirigidas y visibles, antes de determinar el empate en el último puesto. Las personas de Actuación siguen separadas aunque compartan todas sus obras. Si faltan créditos exactos presenta menos puestos, sin completar con nombres no verificados.

El enriquecimiento diario también puede obtener un extracto biográfico público del artículo de Wikipedia enlazado por el QID exacto de la persona, comprobando nuevamente el `wikibase_item` de la página y guardando su revisión. Usa como máximo dos oraciones completas (400 caracteres en ficha; la tarjeta no muestra biografía), con atribución a Wikipedia y CC BY-SA 4.0. Mantiene por separado los datos P27, la descripción breve de Wikidata, el retrato y la fecha de sus comprobaciones; una biografía ya cacheada no obliga a descargar de nuevo las imágenes. La cache y la presentación son comunes para cualquier ficha de persona; el alcance automático actual da prioridad a las personas destacadas de ambas secciones y no recorre masivamente todos los créditos. No usa IA ni llama a proveedores al navegar.

## Nombre nativo y fechas personales

El mismo perfil de persona puede incorporar P1559 (nombre nativo monolingüe) y P569/P570 (nacimiento y fallecimiento), sólo cuando la entidad pública coincide con el QID exacto. Se respeta el rango preferido. Si hay varias formas vigentes del mismo idioma, sólo se elige una cuando coincide exactamente con la etiqueta actual de esa misma entidad e idioma, y se conserva esa procedencia; no se infiere equivalencia entre formas. Si las etiquetas no permiten resolver, se omiten las afirmaciones ambiguas, históricas, desaconsejadas o inciertas; no se utilizan nombres legales/de nacimiento alternativos ni se infiere el idioma por aspecto del texto. Las fechas sólo se aceptan en calendario gregoriano, con precisión de año, mes o día según la afirmación, sin completar componentes ausentes. No se presume si una persona vive cuando falta fecha de fallecimiento.

Los perfiles anteriores siguen siendo legibles sin estos campos. La misma pasada diaria limitada a dos perfiles considera pendientes los datos de identidad no comprobados, y una biografía vigente necesita únicamente una consulta `claims|labels` por QID (sin restringir las etiquetas a español e inglés, para poder verificar la grafía nativa exacta). Los perfiles frescos sin nombre nativo se revisan una vez con esta regla; una respuesta incompleta de etiquetas no marca una variante pendiente como comprobada. Se conserva la fecha de la biografía, el extracto y el retrato, y se reconcilian sólo las ciudadanías verificadas; el resultado se cachea por separado durante 90 días. Si no hay evidencia válida se omite el dato en Inicio y ficha. No se agregan trabajadores, llamadas a IA ni consultas al navegar.

Las banderas se muestran exclusivamente para ciudadanías P27 actuales y documentadas, sin inferir país de origen por nombre o lugar. Cada país debe identificarse exactamente por QID y aportar una asignación ISO 3166-1 alpha-2 vigente P297. Se muestran todas las ciudadanías válidas en orden determinista cuando el conjunto es de hasta cuatro; un conjunto mayor no se recorta arbitrariamente. Se omiten afirmaciones históricas, ambiguas o no verificadas. La consulta batched de países reutiliza la obtención de etiquetas; un perfil anterior puede completar los códigos posteriormente bajo el mismo cupo compartido. Un cupo agotado no marca las banderas pendientes como comprobadas. Una transición de ciudadanía conserva la intersección de QIDs vigentes; una respuesta parcial actualiza sólo la evidencia recibida, y una entidad explícitamente ausente descarta sus etiquetas y bandera. Una afirmación de retrato malformada no elimina el retrato ni sus marcadores de recuperación; la ausencia válida se distingue explícitamente.

Si Dirección no dispone de un retrato real válido, la tarjeta puede mostrar el afiche de una película propia visible, con crédito de dirección de la misma identidad. Prioriza votos IMDb vinculados a una coincidencia verificada actual, luego puntaje y orden estable; salta obras sin afiche disponible. Reutiliza únicamente un afiche manual, sidecar o caché comercial con firma de imagen reconocible, sin buscar externos ni generar imágenes. La ruta estricta de portada vuelve a comprobarlo en la entrega: si desaparece el afiche, devuelve 404, nunca un fotograma. El texto alternativo identifica el afiche como el de esa obra, no como una fotografía de la persona. Cuando el retrato real está disponible recupera prioridad.

La sustitución de retrato ausente también se aplica a Actuación: utiliza únicamente portadas explícitas de una película o serie raíz acreditada al QID actual y al rol, verificadas mediante el mismo modo cover_only. La selección carga las obras candidatas en bloque y la ruta no entrega fotogramas ni genera imágenes; el texto alternativo identifica el afiche y el título de la obra, no un retrato.
