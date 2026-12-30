# Enriquecimiento incremental del catálogo

El job de producción `EnrichCatalogMetadataJob` se agenda diariamente a las 07:00 UTC, habilitado explícitamente con `MELOTRON_DAILY_ENRICHMENT_ENABLED=1` (por defecto no consulta ningún proveedor). Trabaja sólo sobre registros disponibles de la fuente configurada y metadatos técnicos ya indexados; no escanea ni escribe en el NAS, no reproduce archivos, no descarga los datasets de IMDb y no invoca modelos.

Para una recuperación inicial mayor, el mismo servicio tiene una tarea **explícita** y resumible:

```sh
bin/rails 'melotron:enrich_catalog[5000,6000,240]'
```

Los argumentos son máximo de fichas seleccionadas, máximo total de peticiones HTTP y minutos de ejecución (máximo 5000, 10000, 360 respectivamente). Sin argumentos rigen los límites pequeños diarios por categoría, por proveedor y 10 minutos. Es un límite de trabajo, no una promesa de completar todos los datos: una consulta puede aportar varias relaciones o resultar vacía. Todas las consultas se ejecutan secuencialmente, con separación global mínima de 1.1 s; sólo consulta Wikimedia o MusicBrainz según la ficha. Un álbum puede aportar metadatos de las pistas sin consultas adicionales cuando coincide íntegramente el release local por disco, número, título y los identificadores embebidos disponibles. En ausencia de esa correspondencia, la pista queda pendiente para su propia consulta conservadora.

Cada identidad de ficha conserva intentos independientes por proveedor junto a los snapshots existentes. Un resultado positivo tiene intervalo de revisión de 90 días, una ausencia de evidencia 7 días y un error 1 día. Se eligen primero los intentos más antiguos/ausentes dentro de cada tipo, intercalando categorías mediante un cursor persistido. Una reindexación sin cambios materiales no reinicia el intervalo de una colección. No se reintenta masivamente ni se reemplazan valores manuales o valores no vacíos por resultados parciales. Si la identidad vigente cambia entre consulta y escritura, se descarta la respuesta. Se registra ausencia/error sin fingir evidencia. Sólo IDs IMDb vigentes confirmados se envían a Wikidata/Wikipedia; episodios además requieren padre y posición exactos. Películas, series, documentales/vídeos y episodios sin esa identidad se contabilizan como omitidos, disponibles para una resolución de identidad separada. En música se usa el adaptador MusicBrainz con coincidencias conservadoras de álbum/pista y artista, y los metadatos embebidos disponibles; una coincidencia ambigua no crea vínculos. Los enlaces conservan atribución y se generan a partir de identificadores verificados.

Hay un lock no bloqueante común a los enriquecimientos del catálogo de este proceso Rails: el job/Rake incremental, metadata legacy, sinopsis, fuentes Wikidata y franquicias no hacen peticiones simultáneas. La separación de 1.1 s se aplica al job/Rake incremental, no modifica los límites de los comandos legacy cuando se ejecutan solos. Las respuestas de saturación (429/503, o MusicBrainz ocupado) frenan ese proveedor; se respeta `Retry-After` cuando existe y el cooldown persiste en `storage/catalog-enrichment-<source>.json`. Los intentos persisten en `catalog_metadata.enrichment_attempts`, no requieren una migración ni un cursor manual. Una siguiente invocación retoma los títulos pendientes. Los contadores distinguen fichas inspeccionadas, snapshots/relaciones incorporados, ausencias, errores, diferidos, identidades omitidas y peticiones efectivamente intentadas. Las demás tareas manuales de metadata siguen disponibles, separadas del enriquecimiento diario.

## Descubrimiento de identidad pública

Además de las referencias oficiales/manuales de IMDb, el modo `discover` intenta identificar obras que todavía no tienen una referencia segura. Ejecución explícita: `bin/rails 'melotron:enrich_catalog[5000,6000,240,discover]'`. El job diario lo usa exclusivamente si `MELOTRON_CATALOG_IDENTITY_DISCOVERY_ENABLED=1` además de la habilitación diaria. Comparte presupuesto, lock, cursor y cooldown del enriquecimiento normal. El orden ponderado da prioridad a películas y vídeos individuales, luego series y episodios; música mantiene turnos propios.

Se valida una coincidencia única de título o alias exacto, tipo y año (publicación original), no la posición en resultados de búsqueda. Documentales y recitales exigen su clase/género correspondiente de Wikidata. Cuando un QID existe sin IMDb se conserva como tal; no se crea un ID IMDb artificial. Para series sin año se admite título/tipo exactos y dos títulos no genéricos de capítulos de posiciones distintas corroborados por el catálogo público Cinemeta existente. Esas dos anclas se conservan y se revalidan: agregar un capítulo no invalida una serie confirmada. Para episodios se exige padre verificado y temporada/episodio exactos, sin mezclar un ordinal global de la serie con el ordinal de temporada. Cinemeta puede aportar un identificador compuesto parent:season:episode y descripción; no se presenta como IMDb ni inventa puntuación. Si Wikidata tiene relaciones explícitas de temporada y ordinal, se registra también el QID de temporada. Los títulos manuales o locales significativos tienen precedencia. Cuando la evidencia no alcanza se registra motivo (año ausente, ambigüedad, padre/posición no verificados, etc.) y se deja pendiente con TTL; no se asigna un candidato aproximado.

En modo descubrimiento, las pistas sin MBID ni año sólo se enriquecen si el release del álbum concuerda íntegramente por número/disco/título; no se adivina una grabación por nombre. Los álbumes sin año o MBID quedan pendientes. Las identidades de artistas y relaciones musicales se conservan en créditos de MusicBrainz. Las sagas conservan su composición local y las relaciones de franquicia ya verificadas: una nueva identidad pública no se presenta como coincidencia oficial IMDb ni por sí sola crea una saga. No se consultan gustos, perfiles ni archivos de reproducción.

Las fichas identificadas únicamente por evidencia pública verificada quedan bajo el importador incremental. Los comandos legacy de etiquetas, sinopsis y fuentes no las vuelven a resolver mediante una búsqueda más débil ni sustituyen sus resultados verificados. Sin subtipo fiable, un vídeo genérico permanece pendiente. Una consulta fallida no oculta metadata histórica sin identificador contradictorio.


## Pasada dedicada de música

El job diario ya incluye álbumes y pistas. Para avanzar sólo en música
sin revisar películas, series ni modificar el cursor general:

```sh
bin/rails 'melotron:enrich_catalog[5000,30,10,discover,music]'
```

También se puede encolar el mismo `EnrichCatalogMetadataJob` con
`music_only: true, limit: 5000, requests: 30`. Comparte el lock de todo el
catálogo, el límite de 30 solicitudes MusicBrainz por pasada, intervalo
mínimo de 1,1 segundos, plazo y cooldown persistido. No crea otro horario
ni cambia la habilitación habitual del job. Durante un cooldown se
persisten los datos embebidos de la revisión local vigente únicamente;
no se fuerza una consulta. La siguiente pasada elige los intentos más
antiguos, no relee como pendientes las etiquetas embebidas sin cambios.
La cobertura de fuentes depende de la evidencia disponible.

El crédito de artista conserva su identidad pública MusicBrainz cuando
existe. Los sellos discográficos se muestran sólo si constan en una
edición compatible identificada; una coincidencia de grupo sin edición
inequívoca no atribuye sellos ni intérpretes de una edición. No se inventan
miembros de bandas ni etiquetas. Todo queda en SQLite y no se escribe
sobre archivos musicales.
