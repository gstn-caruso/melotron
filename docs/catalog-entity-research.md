# Investigación programada del catálogo

Un solo heartbeat recurrente `ResearchCatalogEntityJob` por minuto utiliza
una cola dedicada con un worker/hilo. Mientras hay trabajo habilitado, el
loop interno consulta cada segundo, durante una ventana acotada de 55 s,
sin crear filas de jobs por cada poll. Si ya se admitió una investigación,
se deja terminar y nunca se inicia otra en paralelo. El loop corta ante
inventario vacío, presupuesto, cooldown o fallo; si el importador tiene
el lock, espera un segundo sin consultar proveedores ni materializar
inventario. El scheduler selecciona una identidad pública vigente y con
investigación vencida; la concurrencia de Solid Queue y el mismo lock de los
importadores convencionales impiden superposiciones. No hay botones o llamadas desde las vistas. Las
fichas consultan dossiers almacenados, separan coincidencias locales exactas
de sugerencias externas y conservan los demás componentes.

La programación no se registra cuando está deshabilitada. Los controles
**no** se activan como parte de esta entrega:
- Aplicación: `MELOTRON_ENTITY_RESEARCH_ENABLED=1` y
  `MELOTRON_ENTITY_RESEARCH_SOCKET` (socket privado existente).
- Host: `MELOTRON_CODEX_ENTITY_RESEARCH_VERIFIED=1`, además de la guardia ya
  existente de cuenta ChatGPT, verificación de inclusión, ambas ventanas de
  cuota numéricas por debajo del 80%, ningún crédito pago ni fallback. Si el
  titular confirma expresamente la política incluida sin recarga, el host puede
  optar sólo para el tipo de solicitud `catalog_entity_research` por
  `MELOTRON_CODEX_ENTITY_RESEARCH_NULL_SECONDARY_VERIFIED=1`: primary numérica
  bajo 80%, secondary explícitamente null o numérica bajo 80%; clave ausente,
  valor inválido o consumo alto bloquean. Los demás agentes siguen estrictos.
- Presupuesto diario: `MELOTRON_ENTITY_RESEARCH_DAILY_LIMIT` entero 1–120,
  default 24. El puente mantiene también su límite agregado de 20 intentos/hora.
  El ledger durable también impide que la investigación general supere
  20 intentos en cualquier hora; otros agentes pueden usar parte del
  límite compartido, que sigue intacto. No se promete una llamada real
  por segundo: cada turno puede durar más y deben respetarse presupuesto,
  cuota, rate limits y espera del proveedor.

Una película, serie, video o episodio necesita identidad IMDb oficial, confirmada o públicamente corroborada con prueba vigente y apropiada al catálogo (episodios: padre y numeración comprobados).
Una saga es elegible sólo con franquicia pública común comprobada por dos o
más obras distintas; un título o carpeta privada no sirve. Un álbum requiere
MusicBrainz release-group vigente y una correspondencia Wikidata verificable
para obtener sus relaciones; cuando no existe, no se inventa una asociación.
Las bandas/artistas se investigan por MBID de créditos públicos persistidos,
sin usar gustos ni historial de reproducción para elegir consultas.
Las pistas no generan miles de turnos propios: contribuyen identidades de
artistas. Las identidades públicas sin IMDb (salvo franquicias QID y álbumes MBID) aún no son semillas. Otros videos, discos, sagas o episodios sin identidad confiable
quedan pendientes de enriquecimiento convencional.

Las fuentes son Wikidata (consultas tipadas predefinidas), MusicBrainz y
ListenBrainz (artistas), y un contexto breve de Wikipedia a partir de una
entidad que la fuente ya devolvió. Wikipedia debe corroborar QID exacto;
los extractos breves atribuidos sólo ayudan a elegir relevancia, nunca
fabrican la relación. El agente usa herramientas aisladas; no dispone de
navegador general, shell, URL libre, datos privados ni descargas multimedia.
La lista conserva hasta cinco hallazgos documentados con motivos variados
y enlaces a evidencia.

Las huellas, publicación, estado y fecha de intento están en el mismo dossier.
La investigación tarda como máximo el turno acotado; tras una publicación se
mantiene 30 días si no cambia la evidencia (mínimo un día entre intentos).
Una falla ambigua no dispara reintentos ni otros turnos automáticos hasta
inspección operativa. Un 429/503 propaga únicamente grupo y tiempo de cooldown
al checkpoint compartido de metadatos (mínimo una hora y respeto Retry-After).
Los resultados existentes nunca se borran al fallar una renovación.

## Consumo observado

Cada solicitud general reclamada crea una fila `public_work_research_attempts`.
El recibo de Codex sólo conserva los contadores oficiales de
`thread/tokenUsage/updated` con el thread y turn efímeros propios:
`inputTokens`, `cachedInputTokens`, `outputTokens`,
`reasoningOutputTokens` y `totalTokens`. Si no se emitieron, son
`null` (no se calculan ni se estiman). El puente lee hasta 0,5 segundos
adicionales para una notificación tardía, sin iniciar otra llamada.
`turn_started` indica que se solicitó turn/start; puede ser desconocido
si se pierde el transporte. Una falla después de solicitarlo puede tener
contadores observados; se preservan sin reintentar. Un intento bloqueado
antes del turno tiene `turn_started=false` y contadores nulos. Sólo la
telemetría numérica, estado y tiempos locales quedan en la base; no se
almacenan prompts, credenciales ni identificadores de cuentas o threads.
Las investigaciones previas a esta migración no tienen contadores
verificables y no se rellenan retroactivamente.

Para un único piloto operativo con los flags habilitados sólo en el proceso
que lo ejecuta, `ResearchCatalogEntityJob.perform_now(once: true)` conserva
la entrada de una sola selección; no activa el heartbeat.

### Reintento excepcional del fallo de transporte diagnosticado

Las versiones previas al arreglo devolvían el objeto `Net::HTTPResponse`
en vez del JSON leído dentro de su callback; la capa de evidencia lo
rechazaba con `invalid_bindings`. El transporte ahora devuelve el JSON
parseado sin relajar tamaño, plazo, HTTP, tipo de contenido ni límites de
búsqueda. Se distinguen tipos de respuesta, envoltura de resultados,
bindings y límite de filas con códigos fijos/redactados.

El scheduler normal sigue sin reintentar fallos ni incertidumbre.
Sólo después de confirmar la versión corregida, el cierre del turno previo
y revisar el diagnóstico exacto de ese intento, un operador autorizado
puede usar una ejecución aislada de
`CatalogResearchSchedule#retry_reviewed_transport(kind:, seed_id:, attempt_id:, expected_total_tokens:, diagnostic: "invalid_bindings")`.
La solicitud exige la semilla pública vigente, el último intento exacto
fallido con contador oficial positivo coincidente, no revisado, y ausencia
de otras investigaciones generales fallidas/en curso; respeta lock,
cooldown, presupuesto y cuota. La aceptación anota el diagnóstico
verificado por el operador y fecha en el intento antiguo (que conserva
estado fallido y sus tokens) dentro del mismo lock que reclama un nuevo
intento. No es un retry automático, no cambia el estado previo fuera de
esa transacción y no se puede usar dos veces sobre el mismo intento.
No autoriza fallos sin comprobante oficial u otros diagnósticos.
