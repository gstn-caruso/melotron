# Descubrimientos externos en fichas audiovisuales (prototipo sin activar)

La ficha de película o serie conserva su relación de obras **locales**. Al pie se agrega una sección independiente con hasta cinco candidatos públicos de tipos distintos, sin obligar a completar categorías: película, serie, cortometraje, documental, artista, álbum/banda sonora y video web. No se crean archivos, pistas o MediaItems; sólo metadatos y enlaces externos. No se consulta a un agente, fuente pública o reproductor al visitar la ficha ni al pulsar Me gusta. Se excluyen identidades que ya están en la biblioteca, aunque estén ocultas o no disponibles.

## Investigación y fuentes

Se reutiliza el cliente aislado de investigación musical y la tabla `PublicWorkResearch`, indexada por tipo e ID público, con token, estado, último resultado válido y firma material. El agente de investigación (Sol) tiene **una** herramienta de búsqueda pública audiovisual con siete relaciones cerradas: director, asunto, franquicia, adaptación, colaboradores, música y video. Puede elegir como máximo cinco búsquedas diferentes en un solo turno. Una resolución previa comprueba que el IMDb canónico de la película/serie corresponde a una entidad única de Wikidata del tipo esperado. Las búsquedas emiten únicamente plantillas SPARQL fijas y QID/IMDb validados. No se proporcionan URLs, consultas libres, historiales ni nombres de archivo al modelo.

Las relaciones de Wikidata:
* P57 mismo director, P921 asunto principal compartido, P8345/P179 franquicia/serie cinematográfica tipada, P144 obra de base compartida, P58/P344/P161 colaboradores documentados.
* P86 compositor musical con MusicBrainz P434, P406 publicación de banda sonora con MusicBrainz release-group P436; sólo álbum cuando la clase de la fuente lo identifica como tal.
* Video web sólo si una entidad de tipo video YouTube explícita Q63412991 tiene P921 apuntando a la obra y P1651 inequívoco; no se supone que un trailer de una película sea un video que la analiza. No hay API/token de YouTube, verificación de disponibilidad en tiempo real ni descarga. La fuente enlazada es la afirmación documentada en Wikidata, y la acción abre la ficha externa.

Se requieren identidades exactas, tipos explícitos y relaciones observadas; las descripciones se generan a partir de referencias de evidencia elegidas y validadas, sin enunciados factuales libres del modelo. Las URLs de fuente y ficha se construyen localmente a partir de IDs. Se omiten ambigüedades, falta de evidencia y coincidencias locales. La lista interna elegible del agente tiene hasta diez referencias comprobadas; la selección reproducible publica máximo cinco, pondera relaciones explícitas y variedad, penaliza repetir motivo/formato y admite sólo dos por motivo principal, agrupando créditos de colaboradores (guion, fotografía y reparto). Si hay un único motivo, devuelve como máximo dos sin rellenar. La API principal es Wikidata; para investigación artística independiente se mantienen MusicBrainz y ListenBrainz de la implementación musical. Los enlaces a MusicBrainz o YouTube en la ficha de cine documentan identificadores afirmados por Wikidata, no implican que se haya accedido a esos servicios ni validado su disponibilidad fuera de los metadatos.

La única red de la herramienta es HTTPS a query.wikidata.org mediante una descarga acotada fija, con límite de tiempo/tamaño y sin proxy o redirecciones. No hay navegador genérico, shell, archivos, credenciales o entorno del agente. Se preservan las guardas de sesión ChatGPT, ambas ventanas observables debajo de 80%, créditos pagos cero, modelo fijo sin sustitución y bloqueo ante turnos inciertos. Esta versión se ha probado sólo con fakes.

## Actualización del piloto

Al terminar importación de metadatos de películas/series, el código considera sólo hasta tres refs públicas explícitamente autorizadas, con correspondencia IMDb oficial o confirmada manualmente. Si la firma de evidencias persistidas relevantes no cambió, no llama al modelo. Si hay cambios, el job tiene debounce de dos minutos; la misma firma nunca provoca otra generación una vez publicada. Cambios de título o identidad que alteren el ID canónico impiden mostrar un paquete de otra obra. Si una investigación falla, el resultado anterior válido se conserva y no hay retry automático incierto. Los gustos personales permanecen locales y no generan trabajo por clic.

Flags separados apagados por defecto:
* Host `MELOTRON_CODEX_SCREEN_RESEARCH_VERIFIED=1`, `MELOTRON_CODEX_SCREEN_RESEARCH_PILOT` (máximo 3 refs movie:tt… o series:tt…).
* Rails `MELOTRON_SCREEN_RESEARCH_ENABLED=1`, `MELOTRON_SCREEN_RESEARCH_SOCKET`, `MELOTRON_SCREEN_RESEARCH_PILOT`.

No activar sin revisión y permiso explícito del piloto. Vista previa y pruebas con película/cortometraje/documental/álbum/video ficticios; ninguna búsqueda real ni descarga.
