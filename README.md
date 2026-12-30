# Melotron

Aplicación web instalable para recorrer y reproducir una biblioteca multimedia local. La interfaz sigue el idioma del navegador entre español e inglés. Si el navegador no indica uno compatible, se usa español o el idioma indicado en `MELOTRON_LOCALE`.

Melotron está pensado para usarse desde el sillón, con la cruceta de un control remoto. Usá las flechas para moverte entre títulos y filas, **OK** para abrir el elemento enfocado y **Atrás** para volver. El reproductor de video ofrece pausa y saltos de diez segundos. En teclado, **Enter** equivale a **OK**, **Esc** permite volver y `/` abre el buscador.

## Puesta en marcha

Se necesita Ruby 4.1.0 (fijado en `.ruby-version` y `.tool-versions` para asdf), SQLite y FFmpeg, incluido `ffprobe`. Para un NAS, el proceso de Rails también necesita acceso a la carpeta compartida.

```sh
bundle install
cp -n .env.example .env
bin/rails db:prepare
```

Configurá `MELOTRON_MEDIA_SOURCE` en `.env` o en el entorno del servidor. Acepta una ruta local o una dirección SMB.

```dotenv
MELOTRON_MEDIA_SOURCE=smb://nas.local/public/multimedia
```

En un escritorio Linux con GVfs, montá primero el recurso SMB y ejecutá Rails como el mismo usuario.

```sh
gio mount 'smb://nas.local/public'
bin/rails melotron:scan
bin/rails server
```

En un servidor sin sesión gráfica, montá el recurso en el sistema operativo con permisos de lectura y usá `MELOTRON_SMB_MOUNT` para indicar la ruta local que corresponde a **toda** la dirección configurada. Por ejemplo, si `public` está montado en `/mnt/public`, usá `MELOTRON_SMB_MOUNT=/mnt/public/multimedia`. Las credenciales se configuran en el montaje.

Abrí [Melotron en el equipo local](http://localhost:3000) para elegir o crear un perfil. Cada persona elige su nombre y un avatar. La contraseña es opcional y se puede agregar desde **Mi perfil**. Podés limitar los registros con `MELOTRON_SIGNUP_CODE`.

Para abrirlo desde otro dispositivo de la red, ejecutá Rails con `-b 0.0.0.0`. Para instalar la PWA en dispositivos de la red, servila mediante HTTPS con un certificado confiable. Los navegadores también permiten el service worker en `localhost`. El catálogo y la reproducción requieren conexión al servidor.

## Recarga automática en desarrollo

Ejecutá `bin/dev` y abrí `http://localhost:3000` (o `127.0.0.1` con el puerto de desarrollo que elijas). Al guardar vistas ERB, helpers, traducciones o archivos CSS, JavaScript e imágenes, [hotwire-livereload](https://github.com/kirillplatonov/hotwire-livereload) recibe los cambios del sistema de archivos y actualiza la página abierta por WebSocket en el mismo servidor. No necesita extensión, puerto adicional ni consultas periódicas al servidor. Se conserva el comportamiento habitual de Turbo para recargar assets modificados.

La recarga está disponible únicamente en `RAILS_ENV=development`, desde orígenes de loopback. No forma parte del bundle Docker de producción ni se activa en tests. Para probar reproducción continua o formularios sin que un cambio de código interrumpa la prueba, suspendé temporalmente la recarga con `bin/rails livereload:disable` y reactivala con `bin/rails livereload:enable`, sin reiniciar Rails.

## CI y releases

GitHub Actions ejecuta `bin/ci` y verifica el arranque del contenedor para los pull requests a `main` y sus merges. Usá [Conventional Commits](https://www.conventionalcommits.org/es/v1.0.0/) en el título del PR y en los commits que lleguen a `main`.

Cada PR tiene su CI completa e independiente. Si llegan varios merges seguidos, un push nuevo a `main` cancela la CI obsoleta (no una publicación en curso ni la CI de un PR). El último push vuelve a ejecutar todas las pruebas, auditoría y arranque Docker. Los reruns son independientes.

La construcción Docker de CI usa BuildKit y restaura las capas de GitHub Actions del scope `melotron-docker-linux-amd64-v1`, incluidas las etapas intermedias de apt y `bundle install`. Los PR y reruns sólo leen ese caché; únicamente el primer intento de un push confiable a `main` lo actualiza. GitHub separa las caches de los refs de PR de la rama principal. El build usa el checkout exacto, consulta la imagen base, carga `melotron:ci` localmente y siempre ejecuta las mismas verificaciones de versión y arranque HTTP. Las capas cambian al modificar su Dockerfile, imagen base, lockfile o archivos de entrada; para forzar una actualización de paquetes del sistema aun sin cambios de base, incrementá la versión del scope en ambos parámetros. No se pasan secretos al build ni se guardan credenciales en las capas. Si el caché falta o caduca, se construye desde cero; un fallo al exportarlo no convierte una compilación válida en un fallo de CI. La primera publicación del caché requiere un build en `main`; para medir las siguientes, buscá `CACHED` en las etapas apt y bundle, no sólo el estado final del job.

Cuando esa CI termina verde, **Publicación de releases** valida el origen del evento y el SHA exacto de `main` antes de publicar un tag `vMAJOR.MINOR.PATCH` y una release de GitHub con `Dockerfile.yml` de ese commit. Una publicación ya iniciada termina sin ser cancelada. El cálculo toma el cambio de mayor impacto entre **todos** los commits y los títulos de los PR incorporados desde el último tag SemVer alcanzable, incluso si hubo pushes intermedios cuya CI fue cancelada. La versión de partida es `0.0.0`.

- **Major** para un cambio incompatible marcado con `!` en el título o `BREAKING CHANGE:` en el pie de un commit.
- **Minor** para una funcionalidad con `feat:`.
- **Patch** para correcciones con `fix:` y para el resto de los cambios.

Antes de desplegar, verificá que la CI del SHA de `main` esté verde **y** que la segunda acción haya publicado, sin draft, la release cuyo tag apunta a ese mismo SHA. Una CI verde por sí sola no implica que el tag/asset ya exista. Si la publicación falla, un rerun sobre el mismo SHA retoma su tag y draft sin cambiarlos ni reemplazar un asset incorrecto; si `main` ya avanzó, se omite el run obsoleto y el siguiente calcula la versión desde el tag reservado, para no reutilizar un número ya asignado. Sus notas públicas abarcan desde la última release publicada con su asset (o todo el historial si aún no hubo ninguna); así un draft o tag reservado pero no publicado no oculta cambios al lector. Un tag fuera de la historia, una colisión o un draft que apunte a otro commit nunca se reasignan automáticamente.

Para construir la imagen localmente, usá el código del tag correspondiente a la release:

```sh
version=v0.0.1
git fetch --tags
git switch --detach "$version"
docker build -f Dockerfile.yml --build-arg "MELOTRON_VERSION=$version" -t "melotron:$version" .
```

El argumento guarda la versión de esa release en la imagen (etiqueta OCI y archivo `RELEASE_VERSION`), que se muestra al pie del catálogo. Si no se proporciona una versión válida, se indica **Sin versión**.

Al ejecutar el contenedor, configurá `SECRET_KEY_BASE` con un valor estable, montá un volumen en `/rails/storage` y montá la biblioteca en modo de solo lectura. Indicá su ruta dentro del contenedor con `MELOTRON_MEDIA_SOURCE`. Rails escucha en el puerto 3000 y espera un proxy que termine HTTPS.

## Biblioteca y catálogo

- En **Biblioteca local**, elegí **Reindexar catálogo**. También podés ejecutar `bin/rails melotron:scan`. Melotron guarda en SQLite el catálogo, los datos de las fichas NFO y los metadatos técnicos que obtiene con `ffprobe`, como la duración, los códecs y las pistas de subtítulos. Desde la web, el catálogo y su enriquecimiento se actualizan en segundo plano; el estado y el resultado se consultan en Biblioteca local. La tarea de consola permite ejecutar solamente el inventario con `bin/rails melotron:scan[inventory]`. Los archivos que conservan su tamaño y fecha de modificación reutilizan los metadatos técnicos guardados.
- Opcionalmente, `MELOTRON_INCREMENTAL_SCAN_ENABLED=1` permite detectar archivos nuevos o revisiones cada tres minutos (`MELOTRON_INCREMENTAL_SCAN_MINUTES`, de 1 a 60). Se publican hasta 50 por pasada, tras dos observaciones estables separadas al menos un minuto; se ignoran archivos ocultos, temporales y vacíos. Preferí copiar con una extensión temporal y renombrar al terminar: dos observaciones no garantizan que una copia pausada haya finalizado. El job prepara hasta diez fichas técnicas pendientes por pasada, guarda su recorrido en storage y no vuelve a probar revisiones ya verificadas. No descarta archivos ausentes, no ejecuta importaciones externas globales ni modifica el NAS; los faltantes y cambios sólo de NFO/sidecars se reconcilian con el reindexado explícito.
- Si falla la lectura de la biblioteca durante el escaneo, Melotron conserva el catálogo anterior. Al completar un escaneo, marca como no disponibles los archivos que faltan y conserva sus fichas y su actividad. Si reaparecen en la misma ruta, recuperan su ficha y su historial. El pie indica la fecha y hora argentina de la última incorporación persistida a esa fuente, no el último reindexado, modificación de metadatos o consulta.
- En las secciones del catálogo y en sus fichas, las películas y series muestran el mismo póster comercial en vertical. La importación usa los archivos locales `poster` o `*-poster` y busca los que faltan en Cinemeta por identificador de IMDb o por título. Los pósters se guardan en `storage/posters/`. Podés recuperar los que falten sin volver a recorrer la biblioteca con `bin/rails melotron:posters`. [Cinemeta](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/advanced.md#understanding-cinemeta)
- Las películas muestran la sinopsis debajo del año en el idioma de la interfaz, con inglés como alternativa. Melotron guarda en SQLite las sinopsis del NFO y las que trae de Wikipedia. Para obtener estas últimas, ejecutá `bin/rails melotron:synopses`. La importación busca por identificador de IMDb cuando está disponible, o por título y año. La ficha acredita el texto a su artículo de Wikipedia.
- Las fichas muestran etiquetas, dirección y reparto de Wikidata y Cinemeta, y créditos de MusicBrainz para álbumes y canciones sueltas. Melotron también usa los NFO y las etiquetas incluidas en los archivos de audio. **Películas relacionadas** y **Música relacionada** enlazan a títulos disponibles en la biblioteca con temas, géneros o créditos en común. El reindexado actualiza los datos, incluidos los géneros de las series identificadas por IMDb. También podés ejecutar `bin/rails melotron:metadata` para importar los metadatos, o indicar `films`, `series` o `music` entre corchetes.
- `bin/rails melotron:metadata_coverage` mide, sin red ni escritura de datos, entradas disponibles, campos cubiertos/faltantes y fuentes por tipo. Cuenta resultados vigentes (no intentos vacíos ni metadatos de una identidad anterior). NFO cuenta sus géneros, etiquetas y créditos persistidos; los campos locales pueden estar presentes aunque no se conozca su origen. La duración técnica (`file_duration`) requiere la revisión actual del archivo; la nominal del proveedor (`provider_runtime`) se mide aparte y nunca suple la técnica. En series la nominal es por título, no suma de episodios. Los álbumes no se evalúan por duración total ni los tracks por sinopsis o título original.
- Para completar de a poco, ejecutá `bin/rails 'melotron:metadata[films,,20]'` (también `series` o `music`): procesa hasta 20 pendientes por tipo (películas/series, álbumes o canciones sueltas), conserva los resultados frescos, aplica la vigencia habitual de 90/7 días y presenta la cobertura antes/después. El comando imprime un cursor de continuación, por ejemplo `bin/rails 'melotron:metadata[films,,20,movie:25]'`, aun si falla un proveedor; así se puede avanzar al siguiente lote sin ocultar la falla. Repetí sin cursor para reintentar los pendientes de todos los lotes; no combina `force` con límite. Conserva los NFO, los campos locales, los perfiles y el NAS. Las tareas existentes `melotron:imdb` (dataset local o descarga oficial, modo dry-run/apply) y `melotron:synopses` también presentan cobertura persistida antes/después.
- Para revisar coincidencias dudosas de IMDb, `bin/rails 'melotron:imdb_review[/ruta/dataset]'` lista en JSON las películas/series pendientes con ID local, motivo y candidatos (ID IMDb, título, año y tipo). Usa los archivos oficiales locales; no descarga ni modifica nada. Después de verificar el título, `bin/rails 'melotron:imdb_decide[/ruta/dataset,movie,42,tt1234567,confirm]'` guarda una elección explícita y sus metadatos verificados; `reject` descarta un candidato aún no vinculado. El tipo `series` vincula la serie y habilita la identificación de episodios por temporada/número al volver a importar. Una coincidencia antes ambigua no se vuelve automática al descartar un candidato. Las decisiones se conservan mientras la identidad local no cambie; se puede confirmar un ID distinto del anterior si fue un error. La ficha e histórico usan la elección, sin alterar archivos, NFO ni actividad. La caché de póster usa una clave nueva para la elección manual, pero mantiene los archivos existentes y respeta el arte local; se puede ejecutar la importación de pósters de nuevo. Las sinopsis ligadas a otro ID se ocultan y se vuelven a consultar por el ID confirmado.
- Las **playlists musicales** se crean desde Música → Mis playlists. Son privadas de cada perfil y conservan título, carátula y orden de pistas (incluidas repeticiones); no copian ni alteran los archivos de audio. Se pueden importar archivos M3U8 UTF-8 con referencias relativas a la raíz de la biblioteca: rutas externas, absolutas, con traversal o pistas no catalogadas se omiten e informan. Descargá la M3U8 y guardala en la raíz para usarla con otros reproductores que compartan esa biblioteca; Melotron nunca escribe en el NAS. La carátula, que M3U8 no almacena de forma estándar, se guarda separadamente en SQLite tras validar y convertir una imagen local a WebP de hasta 512 KiB. El backup habitual de SQLite conserva también las playlists y sus carátulas.
- Las fichas y tarjetas de video respetan su portada propia (manual, indexada o comercial) y después reutilizan sólo imágenes locales existentes. El nuevo contenido o una revisión real del archivo sin imagen válida prepara automáticamente el primer fotograma útil en segundo plano (primeros diez segundos, un decodificador por biblioteca). No se extrae al navegar, no se consulta un proveedor y no se escribe en el NAS.
- Para detectar previsualizaciones faltantes, `bin/rails 'melotron:video_previews[plan]'` informa cantidades por tipo sin encolar. `bin/rails 'melotron:video_previews[apply,20]'` encola hasta 20 solicitadas, omite las ya pendientes y admite un tercer argumento opcional con el ID de serie. `bin/rails 'melotron:video_previews[backfill,20]'` inicia explícitamente una preparación finita de episodios existentes, con cursor persistido y hasta 20 solicitudes de video pendientes por biblioteca; no se inicia al desplegar. La importación aplaza los IDs nuevos o modificados que exceden las 20 solicitudes pendientes en un job de continuación (sin barrer la biblioteca). Si la cola no avanza o falla el encolado durante sus comprobaciones limitadas, la continuación queda como fallo explícito en la cola, sin reintento indefinido. Los fallos de conversión no se reintentan automáticamente.
- Las tareas anteriores `melotron:episode_thumbnails[ID_DE_SERIE,1,12]` y `melotron:extra_thumbnails[ID_DE_SAGA,12]` permanecen disponibles como preparación explícita y limitada.
- En **Música**, los álbumes se reproducen desde su ficha. La barra inferior permite recorrer la cola, cambiar de pista y activar la reproducción aleatoria o la repetición. El volumen de audio y video se ajusta desde el sistema operativo.
- Melotron reproduce el original cuando el navegador lo admite. Si hace falta, FFmpeg cambia el contenedor o convierte las pistas incompatibles mientras las envía al navegador. La adaptación de video conserva la resolución y la frecuencia de cuadros. Para el audio, intenta conservar el códec o usar FLAC antes de recurrir a AAC o Vorbis. El reproductor permite elegir la pista de audio y los subtítulos de texto. El original queda disponible para descargar si falla la reproducción. El NAS se usa en modo lectura.
- **Historial** y **Mi lista** pertenecen a cada perfil y se acceden desde los enlaces del pie del catálogo. **Inicio** conserva las reproducciones pendientes y los carruseles de la biblioteca. El buscador de la cabecera abre una página dedicada. Las fichas de películas, series y capítulos permiten participar en la discusión comunitaria local sin exigir haber terminado la reproducción. Las antiguas reseñas privadas no se muestran ni se modifican.
- Las selecciones personalizadas y semanales conservan sus datos, servicios y tareas programadas, aunque ya no se muestran ni se generan al visitar Inicio o las secciones. Solid Queue revisa las recomendaciones persistidas cada hora y puede recuperar solicitudes semanales previas. [Solid Queue](https://github.com/rails/solid_queue#recurring-tasks)
- **Letterboxd** permite traer el diario público por RSS o importar `reviews.csv`, `comments.csv`, `ratings.csv`, `watched.csv`, `watchlist.csv` y `diary.csv`. Para vincular una cuenta al perfil, la instalación necesita acceso aprobado a la API. La lectura y publicación de reseñas de películas desde Melotron se retiró; las importaciones RSS/CSV, los registros históricos y la discusión pública local se conservan. Configurá `MELOTRON_LETTERBOXD_CLIENT_ID` y `MELOTRON_LETTERBOXD_CLIENT_SECRET`, y registrá como URL de retorno `/perfiles/letterboxd_callback` en el dominio de la app. Esto habilita **Conectar con Letterboxd** en los perfiles protegidos con contraseña. [Acceso a los datos de Letterboxd](https://letterboxd.com/api-beta/) · [Exportación de Letterboxd](https://support.letterboxd.com/hc/en-us/articles/15179196880911-Can-I-get-a-copy-of-my-account-data)
- **IMDb** acepta el CSV de valoraciones de cada persona. Para cargar los puntajes públicos y datos de título (títulos original/principal, años, duración, géneros y cantidad de votos) de películas, series y episodios en una instalación personal, ejecutá `bin/rails melotron:imdb` después de indexar la biblioteca. La tarea vincula los títulos por identificador IMDb o por título y año. Las series sin año se vinculan cuando hay una coincidencia única por título. Para episodios también usa la serie, el número de temporada y el número de episodio. Desde la ficha podés abrir IMDb para puntuar o escribir una reseña. [Exportación de IMDb](https://origin-help.imdb.com/article/imdb/featured-content/ratings-faq/G67Y87TFYYP6TWAV) · [IMDb Non-Commercial Datasets](https://developer.imdb.com/non-commercial-datasets/)
  Para reutilizar los tres archivos oficiales ya descargados, indicá su directorio: `bin/rails 'melotron:imdb[/ruta/datasets,apply]'`. Para comprobar coincidencias sin persistir: `bin/rails 'melotron:imdb[/ruta/datasets,dry-run,20]'` (límite opcional de títulos locales, no del tamaño de los archivos). Sin directorio, la tarea obtiene sólo los datasets oficiales necesarios, una vez cada uno en un directorio temporal y los elimina al terminar; el modo `dry-run` tampoco conserva cambios. Para planificar y aplicar sin descargar dos veces, reutilizá el mismo directorio local. Un import parcial no borra títulos no seleccionados; coincidencias no confirmadas no sustituyen vínculos vigentes. Los datos quedan separados de NFO y otros proveedores y se invalidan si cambia la identidad de catálogo. No publica ni redistribuye datasets.
  En producción, `RefreshImdbRatingsJob` se ejecuta a las 05:00 UTC (02:00 en Buenos Aires), descarga únicamente `title.ratings.tsv.gz` y actualiza el puntaje ponderado y votos vigentes de títulos disponibles ya identificados. Sin capturas históricas ni consultas al abrir una ficha; las valoraciones personales y las observaciones históricas previas se conservan intactas. Para solicitar una actualización al worker: `bin/rails runner 'RefreshImdbRatingsJob.perform_later'`.
  Information courtesy of IMDb (https://www.imdb.com). Used with permission. Sólo uso individual, personal y no comercial, según [licencia de IMDb](https://help.imdb.com/article/imdb/general-information/can-i-use-imdb-data-in-my-software/G5JTRESSHJBBHTGX); no scraping ni acceso público al catálogo importado.
- **Rotten Tomatoes** y **Letterboxd** aparecen junto a IMDb cuando hay datos. Ejecutá `bin/rails melotron:film_sources` después de importar los identificadores de IMDb o las sinopsis de Wikipedia. La tarea guarda los enlaces y puntajes registrados en Wikidata, con la fecha cuando está disponible. [Rotten Tomatoes en Wikidata](https://www.wikidata.org/wiki/Property:P1258)
- **Comentarios y puntajes de los perfiles** aparecen en las fichas de películas, series y capítulos. Cada perfil puede publicar varios comentarios y guardar un puntaje de media estrella a cinco por título. En las secciones del catálogo podés ordenar por IMDb, Rotten Tomatoes, promedio de los perfiles o **Popularidad**. La popularidad promedia los puntajes disponibles de IMDb y Rotten Tomatoes en una escala de diez. Los títulos sin datos para el orden elegido aparecen al final de su sección.
- **Last.fm** se configura en **Mi perfil**. Cada persona guarda su propia clave de API y puede consultar los artistas más escuchados en **Ver artistas de Last.fm**. El secreto de API es opcional y habilita la autorización web. Ambas credenciales se guardan cifradas. [API de Last.fm](https://www.last.fm/es/api/show/user.getTopArtists)

SQLite, las miniaturas y los subtítulos preparados se guardan en `storage/`. La adaptación durante la reproducción se transmite sin crear copias en disco. Si usás un proxy inverso, permití que entregue esas respuestas por partes desactivando el almacenamiento en búfer para `/titulo/*/compatible/*`. Al mover la base de datos, conservá el mismo `secret_key_base` de Rails para que las credenciales guardadas se puedan descifrar.

## Edición manual del catálogo

Los perfiles autorizados de Administración pueden abrir **Editar** desde las fichas de películas, series y álbumes. Las fichas normales son de consulta; Guardar aplica sólo los campos modificados y Cancelar vuelve a la ficha sin guardar. Se pueden corregir el título visible, año, sinopsis, géneros, países, créditos pertinentes y carátula. Cada campo manual muestra su procedencia y su valor original puede restaurarse por separado; las correcciones manuales sobreviven al indexado y al enriquecimiento. No alteran las identidades, datos importados, puntajes IMDb, archivos ni historial de los perfiles.

Las imágenes elegidas se validan y convierten a WebP rasterizado en `storage/manual-artwork/` (JPEG/PNG/WebP, máximo 8 MB y 4096 px por dimensión). No se aceptan URLs ni SVG; no se escribe en el NAS. El valor original se recupera al restablecer la carátula. El almacenamiento persistente de Melotron conserva estas imágenes junto a la base de datos.

## Administración de la biblioteca

El panel **Administración** es independiente de Biblioteca local y está deshabilitado de forma predeterminada. Configurá `MELOTRON_ADMIN_PROFILE_IDS` con los identificadores numéricos de los perfiles locales explícitamente autorizados (separados por comas). El operador debe configurar la contraseña de cada perfil antes de incluir su ID; la inscripción de contraseña por autoservicio se bloquea para un perfil autorizado sin contraseña. Cada administrador debe volver a iniciar sesión con su contraseña; una sesión anterior sin contraseña no habilita el panel. No se asignan permisos automáticamente. El acceso se comprueba tanto al consultar el panel como al solicitar una comprobación.

Desde el enlace Administración del pie se consultan los faltantes confirmados por el último indexado completo, las incidencias y los candidatos a duplicados por tamaño o por identidad IMDb de películas. Visualizar el panel no inspecciona el NAS. **Comprobar siguiente lote** encola como máximo diez archivos, priorizando los nunca comprobados o con revisión nueva y después los más antiguos. Cada hallazgo incluye su fecha y resultado; si falla el acceso al origen, se conservan los hallazgos anteriores. Una inspección no confirma que un archivo falte ni cambia el índice; para confirmar faltantes, se mantiene el reindexado en Biblioteca local.

La comprobación explícita SHA-256 se limita a archivos de hasta 128 MiB, se realiza individualmente en segundo plano y sólo compara hashes de la revisión vigente, indicando la fecha de la última verificación. Un grupo de mismo tamaño nunca se presenta como duplicado exacto sin verificación. Las incidencias de reproducción registradas corresponden a fallos de acceso al archivo observados por el servidor, no a todos los errores del decodificador o navegador. No se guardan usuarios, historial de actividad ni detalles privados para este diagnóstico. No se escriben, mueven ni borran archivos originales.

## Imagen de bienvenida

[Ambiente](public/images/ambiente.webp) se generó con ImageGen integrado. Es una imagen de bienvenida y de biblioteca vacía. Las fichas del catálogo usan el origen configurado.

> Photorealistic cinema still for a dark home cinema web app banner. Widescreen landscape 16:9 JPEG-like, quality film photography. Far above an ocean of clouds at a blazing amber-orange sunset, an enormous ringed gas giant dominates the RIGHT half, with its huge diagonal thin luminous planetary rings sweeeping from upper center across to the upper right. Dense glowing amber, smoke and soft gray clouds below, a single small full-body explorer in a dark space suit with no logos on a craggy dark ridge, standing at 72 percent from the left, low center right, looking up at the planet. Rich copper sunset and warm ivory rim light contrasted with deep ink shadows. Keep the LEFT 40 percent dark neutral twilight with very little hard detail for white text overlay. Distant rocky mountain silhouettes. Atmosphere and grain, grand scale, original sci-fi film aesthetic, editorial still shot on film. Wallpaper, edge-to-edge image, no typography, no characters in foreground left, no words, no border, no interface.

### Rutas canónicas del catálogo
`GET /inicio` es el índice global. Los enlaces de categorías y filtros usan el mismo recurso (por ejemplo, `/inicio?tipo=movies` y `/inicio?tipo=music&vista=year`); sin selección se conserva Inicio, y `categoria` sola sigue abriendo una agrupación editorial. Queda deprecado `GET /explorar`; los enlaces antiguos redirigen a `/inicio` conservando la consulta. No se ha definido fecha de retirada.

### Rutas canónicas de álbumes
La ficha de un álbum o CD se identifica por `GET /albums/:id`, donde `id` es el identificador existente de la biblioteca. No cambia su metadata ni sus pistas. Queda **deprecado sólo el GET de detalle de álbum** en `/coleccion/:id`: sigue aceptando enlaces guardados y redirige a la ficha canónica conservando la consulta, sin fecha prevista de retirada. Las demás colecciones y los endpoints auxiliares ya usados por portadas, favoritos y edición conservan sus rutas actuales, al igual que la reproducción de las pistas.

### Almacenamiento de colecciones personales retiradas

La funcionalidad de colecciones personales se retiró. Las tablas históricas `personal_collections` y `personal_collection_entries` se conservan sin migración destructiva, con sus relaciones existentes, para permitir rollback. No se accede a esas tablas desde ninguna ruta ni ficha activa. Las playlists musicales, álbumes, series, sagas y favoritos son funcionalidades independientes.

### Renombres físicos de recitales

La clave canónica de una grabación de recital sin fecha completa puede depender de su ruta, por lo que renombrar el archivo no basta para conservar enlaces. En mantenimiento, capturá los grupos de ConcertCatalog antes del cambio, conservá los IDs de MediaItem y la firma del archivo, y después del reindex verificá que el grupo mantenga sus miembros en el mismo orden. Sólo entonces, dentro de la misma transacción de reconciliación, invocá ConcertKeyAlias.record_verified_rename!(before: grupo_anterior, after: grupo_actual, catalog: catalogo_actual). Esta operación explícita registra el alias de la clave anterior y actualiza favoritos y recomendaciones exactos de esa fuente; rechaza colisiones, ciclos y cambios de pertenencia. No se generan aliases al navegar ni se deducen por similitud de títulos. Si aparece una grabación distinta en la ruta anterior, la clave reservada sigue identificando el recital original y el reemplazo recibe su propia clave canónica; nunca se reasigna el enlace viejo a un archivo nuevo. Conservá el manifiesto físico y backup necesarios para revertir, porque la BD y el NAS no comparten una transacción atómica.


### Sagas audiovisuales

Melotron guarda las sagas y sus vínculos a obras locales. La detección automática
usa raíces exactas del catálogo: serie más películas/OVA/OAD/extras explícitos
o carpetas de franquicias declaradas. No agrupa por semejanza de nombres ni
mueve archivos. La ruta `/sagas/:id` y el vínculo de cada ficha consultan
sólo las relaciones persistidas; las obras no disponibles dejan de mostrarse.

Para detectar el histórico sin leer el NAS:

```sh
bin/rails 'melotron:sagas[20]'
# Si indica una raíz de continuación:
bin/rails 'melotron:sagas[20,Anime/Franquicia]'
# Confirmar explícitamente una carpeta de películas que represente una saga:
bin/rails 'melotron:saga_confirm_folder[Películas/Saga]'
# Generar otra vez una sola saga:
bin/rails 'melotron:saga_regenerate[1]'
```

La generación editorial usa exclusivamente Codex App Server, a través de
un puente Unix local y restringido. Sin `MELOTRON_SAGA_CODEX_SOCKET` configurado
no hay inferencia y las fichas deterministas siguen disponibles. No se
reutiliza el modelo Ollama de otras funciones ni se cambia a otra API.
[Configuración segura del puente y control de cupo](docs/codex_saga_bridge.md).
La respuesta sólo
contiene texto plano, referencias de portada existente y orden de las obras
no episódicas ni extras; Rails valida todos los IDs y roles. Temporadas
y extras conservan la organización comprobable del catálogo. Las sagas
con demasiadas obras conservan la ficha local, sin mandar un prompt gigante.

Nuevos registros del índice bajo una raíz reconocida marcan únicamente
esa saga para regeneración post-commit, con dependencia de la firma de
miembros y debounce. La recarga de una página, la actualización de metadata
o el reindexado idéntico no invocan el modelo. Un error conserva la ficha
anterior y requiere reintento explícito; la recuperación de encolado es
acotada. El editor de administración permite corregir título/resumen/portada,
excluir miembros o añadir una obra existente con su enlace local
(`/titulo/ID` o `/coleccion/ID`) sin tocar otras fichas ni el NAS.

- Inicio temático es opt-in con `MELOTRON_HOME_THEMES_ENABLED=1`. Cada película/serie/documental tiene como máximo un tema principal; sin evidencia vigente queda en **Otras**. Las sagas son una sección suplementaria sin reemplazar las obras individuales. Para inicializar una clasificación revisada, validar el manifiesto local exacto con `bin/rails 'melotron:home_themes[/ruta/manifiesto.json,plan]'` y sólo después ejecutar `...[...,apply]`; exige identidad, tipo, ID y biblioteca actuales por fila, sin llamadas a proveedores, y rechaza por entero un manifiesto ambiguo. No se copia un catálogo de ejemplo a producción.
- La paleta de fichas cinematográficas se activa con `MELOTRON_POSTER_PALETTE_ENABLED=1`. Para preparar el caché de arte ya disponible antes de activarla: `bin/rails 'melotron:poster_palettes[plan]'` no decodifica; `bin/rails 'melotron:poster_palettes[apply,20]'` prepara hasta 20 paletas faltantes, sin descargar arte ni consultar agentes. Los pósters importados o manualmente modificados durante el uso se procesan mediante el job local. Una visita sólo lee el caché vigente; sin arte válido usa un fondo neutro. El contexto Sol sigue siendo opcional y separado.
  Una escena de saga expresamente elegida por la persona también puede publicarse mediante `bin/rails 'melotron:curated_saga_scenes[/ruta/manifiesto.json,plan]'` y luego `apply` usando identidad exacta y plantilla permitida. No simula una respuesta de Sol; una publicación válida de Sol conserva prioridad y una selección curada sólo se aplica a su identidad vigente.
- Sinopsis breves persistidas: `MELOTRON_BRIEF_SYNOPSIS_ENABLED=1` muestra exclusivamente una publicación vigente y elimina el desplegable. Las fuentes y correcciones manuales completas se conservan. Preparación local previa a activar: `bin/rails 'melotron:brief_synopses[plan]'`, y `bin/rails 'melotron:brief_synopses[apply,50]'` en lotes de hasta 50 obras pendientes. El job selecciona hasta tres frases completas iniciales cuando existe texto fuente y conserva su atribución; no inventa argumentos ni llama un modelo. Las descripciones breves de Luna que ya existen son fuente válida, no se activa Luna por esta función.
