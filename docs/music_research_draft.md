# Investigación musical externa (prototipo sin activar)

La sección `/recomendaciones` no mezcla los artistas recomendados con la biblioteca ni crea archivos/pistas. Una publicación pública de investigación se guarda por MBID de artista, independiente de perfiles. Las razones personales se resuelven en Rails a partir de favoritos, reproducciones y finalizaciones de los artistas acreditados de la biblioteca; ningún perfil, historial, ruta, título de archivo o preferencia se transmite al agente. La vista sólo lee el resultado persistido y excluye los artistas ya presentes por identidad exacta o nombre conservador.

## Una investigación por turno

El agente de investigación usa el modelo Sol, con protocolo independiente de la presentación visual. En la versión instalada Codex 0.180.0, el esquema generado por `codex app-server generate-json-schema --experimental` define `isolatedDynamicTools: true` (sin instrucciones, MCP ni herramientas integradas heredadas), `environments: []` (ningún entorno), las herramientas `function` y callbacks `item/tool/call` con threadId, turnId, callId, tool y arguments. Este prototipo sólo autoriza dos herramientas dinámicas públicas:

* `similar_artists`: el artista semilla es fijo (MBID autorizado), consulta artistas similares de ListenBrainz. No recibe texto libre ni URL.
* `artist_context`: el agente puede escoger hasta tres MBID que la búsqueda anterior haya devuelto; consulta géneros y relaciones de MusicBrainz, compara contra la semilla y entrega referencias de evidencia. No puede explorar un ID arbitrario, archivo, red local, navegador genérico ni credencial.

Un turno puede efectuar hasta cinco lecturas públicas; se rechazan callbacks ajenos, repetidos o fuera de alcance. Las URLs son construidas por el código y las conexiones sólo admiten HTTPS, hosts/rutas/parámetros fijos, sin proxy o redirecciones, con límite de tiempo/tamaño y espaciado de solicitudes. El modelo elige orden y evidencias, no redacta hechos o enlaces libres: la aplicación produce las explicaciones comprobables. Se distingue explícitamente la similitud hallada por ListenBrainz de las escuchas de la grabación, que no son una probabilidad ni puntaje de similitud. Las relaciones directas y géneros se atribuyen a MusicBrainz; no se supone un sello, un colaborador o una influencia musical sin documentación. Fuentes: https://listenbrainz.readthedocs.io/en/latest/users/api/core.html y https://musicbrainz.org/doc/MusicBrainz_API .

Las otras tareas de Astra, Sol (tapas/fondos) y Luna conservan sus contratos sin herramientas. El puente mantiene sesión ChatGPT esperada, las dos ventanas de cuota numéricas bajo 80%, créditos de pago cero, modelo fijo, sin fallback y bloqueo ante turno incierto. No se probaron turnos reales ni llamadas a proveedores de música.

## Persistencia y límites del piloto

`ArtistResearch` persiste el último paquete público válido, fecha, estado y token. El job diario sólo considera el piloto explícito (máximo 3 artistas); evita repetir el día actual, conserva la publicación anterior ante fallo y requiere revisión humana antes de reintentar un fallo que pudo consumir un turno. Ninguna visita ejecuta el job. Los metadatos MusicBrainz de nuevos imports conservan el MBID del crédito; un perfil explícitamente elegido permite vincular hasta tres obras antiguas por URL/MBID documental exacto, con coincidencia singular de artista y sin alterar otras claves/timestamp de fuente. La prueba sintética demuestra la vinculación y no consulta proveedores reales. Si no hay identidad inequívoca, no hay recomendación; no se adivinan artistas por nombre.

Configuraciones requeridas y apagadas por defecto:
* Host: `MELOTRON_CODEX_MUSIC_RESEARCH_VERIFIED=1`, `MELOTRON_CODEX_MUSIC_RESEARCH_PILOT` (MBID exactos separados por coma).
* Rails: `MELOTRON_MUSIC_RESEARCH_ENABLED=1`, `MELOTRON_MUSIC_RESEARCH_SOCKET`, `MELOTRON_MUSIC_RESEARCH_PILOT`; opcional `MELOTRON_MUSIC_RESEARCH_PROFILE` para vincular antiguas obras del perfil expresamente elegido.

No activar sin revisión del puente, aprobación específica de los artistas del piloto, comprobación de cuota incluida y límites de proveedores. Este desarrollo es local y prueba únicamente respuestas sintéticas. No hay recomendación externa real generada todavía.
