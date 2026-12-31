# TV

La sección TV es independiente de los archivos multimedia de la biblioteca. El mapa local muestra áreas con señales configuradas y la selección actual. El selector nativo y su botón permiten elegir también con teclado, mando o sin JavaScript; las áreas diminutas incorporan puntos de referencia. Las fronteras sirven para navegación, no expresan una posición sobre soberanía. La lista inicial es pequeña: distingue los canales con reproductor integrado autorizado de los que sólo tienen una página oficial. No es un inventario global ni una comprobación de que las señales estén reproduciéndose ahora.

## Fuentes oficiales del directorio inicial

Los enlaces se comprobaban como páginas públicas de emisión el 30/12/2026 ART, sin descargar ni reproducir el contenido:

- Argentina: [Canal 7](https://www.canal7.com.ar/vivo), [TN](https://tn.com.ar/envivo/24hs/), [C5N](https://www.c5n.com/vivo), [Crónica TV](https://www.cronica.com.ar/cronicahd/no-te-pierdas-cronica-tv-en-vivo/).
- Brasil: [TV Brasil](https://tvbrasil.ebc.com.br/webtv/) (reproductor integrado), [TV Câmara](https://www.camara.leg.br/tv/como-sintonizar) (reproductor integrado).
- Chile: [TVN](https://www.tvn.cl/en-vivo), [TV Chile](https://www.tvn.cl/tvchile), [NTV](https://www.tvn.cl/senal-ntv).
- México: [Canal Once](https://www.canalonce.mx/en-vivo).
- España: [La 1 / RTVE Play](https://www.rtve.es/play/videos/directo/la-1/).
- Alemania: [Das Erste / ARD](https://www.ardmediathek.de/live).
- Qatar: [Al Jazeera English](https://www.aljazeera.com/video/live).

Algunos programas o territorios pueden tener restricciones. Las páginas oficiales son alternativas y sólo se abren al pulsar su enlace. No se extrajeron URLs internas de reproductores, tokens, manifiestos ni segmentos. El directorio incorpora los códigos de inserción publicados por las emisoras en sus páginas: Crónica TV (video YouTube hw4uHyct4vg, titulado CRÓNICA EN VIVO LAS 24 HORAS) y Al Jazeera English (gCNeDWCI0vo, titulado Al Jazeera English | Live). El 30/12/2026 ART, el endpoint oficial YouTube oEmbed confirmó código de iframe y autor para ambos. Esto prueba que se ofreció una inserción, no que la emisión esté activa o disponible en todos los territorios. TV Câmara publica expresamente otro código de incorporación en su página [Ao Vivo](https://www2.camara.leg.br/camaranoticias/tv/aoVivo.html), con ruta www2.camara.leg.br/camaranoticias/tv/embedAoVivo.html; verificamos HTTP 200 y ausencia de cabeceras de bloqueo de iframe, y que su HTML contiene un reproductor de vídeo. Descartamos el endpoint moderno www.camara.leg.br/tv/aovivo/embed porque responde SAMEORIGIN. Los [términos oficiales](https://www.camara.leg.br/tv/termos-de-uso/) permiten retransmisión legislativa con atribución. TV Brasil publica en su [Web TV oficial](https://tvbrasil.ebc.com.br/webtv/) un iframe EBC de origen distinto, https://aovivo.ebc.com.br/embed-tvbrasil.html; comprobamos HTTP 200 sin cabeceras de bloqueo de inserción, sólo metadatos HTML. La emisora advierte que su programación web depende de derechos de emisión. No reproducimos ni descargamos vídeo para verificarlo. Si la emisora retira la señal, el operador puede actualizar su identificador comprobado.

## Señales locales autorizadas

El operador puede crear o actualizar `storage/tv_channels.json` (archivo persistente, no versionado), en UTF-8. Es un array de registros, hasta 512 y 256 KiB. No requiere redeploy. Los códigos de país son los del selector. Cada registro tiene nombre y enlace a la página oficial. Sólo para una señal que el operador haya comprobado como autorizada para reproducción directa, puede proporcionar también `stream_url` y `authorized: true`. Ejemplo sintético, no es un canal real:

```json
[
  {
    "country": "AR",
    "name": "Señal de ejemplo",
    "official_url": "https://example.com/television",
    "stream_url": "https://example.com/directo.m3u8",
    "authorized": true
  }
]
```

Para un reproductor YouTube publicado explícitamente por la emisora, usar en su lugar `youtube_id` (exactamente 11 caracteres admitidos) y `authorized: true`; no se acepta una URL de iframe arbitraria ni varios modos simultáneamente. Para los endpoints fijos publicados de TV Câmara y TV Brasil se admite `official_embed: "camara"` o `official_embed: "tvbrasil"` con autorización, país BR, nombre y página oficial exactos; no se aceptan otros proveedores arbitrarios. Se aceptan URLs HTTPS públicas sin credenciales, query, fragmento o puerto alternativo, con formato directo HLS (.m3u8), MP4 o WebM. No poner tokens, credenciales, identificadores secretos ni URLs de acceso privado en el archivo: sus señales se presentan a todos los perfiles de Melotron. Para ampliar un enlace incluido inicialmente, conservar país, nombre y URL oficial exactos. Los registros inválidos se omiten y se indica el problema sin imprimir sus valores; el archivo inexistente es normal.

El reproductor nativo del navegador y el iframe oficial sólo se activan al pulsar «Ver señal», sin proxy, grabación, transcodificación, historial ni media requests al cargar la página. Liberan la fuente o eliminan el iframe al detenerse, cambiar de canal o navegar. YouTube utiliza su [reproductor embebido estándar](https://developers.google.com/youtube/player_parameters) (www.youtube.com), sin leer cookies, tokens ni modificar restricciones del navegador; Premium depende de la sesión y políticas del proveedor, no se garantiza. Junto al iframe oficial TV Câmara se usa sandbox sin navegación superior ni popups, controles propios y política de referencia de sólo origen cuando es cross-origin, necesaria para el reproductor. Al elegir la inserción, el navegador se conecta a YouTube; antes del clic no hay iframe ni llamada a ese proveedor. TV usa navegaciones de página completa y CSP específica: sólo las rutas de iframe expresamente admitidas para el país (o ninguna), medios locales y los orígenes HTTPS directos autorizados del país. Si un manifiesto requiere otros orígenes, no los descubre ni amplía la política automáticamente. HLS depende de soporte nativo de cada navegador; si no lo admite, queda el enlace oficial. No se eluden DRM, bloqueos regionales ni autentificaciones de proveedores. La configuración no importa listas de terceros ni instala un job.

## Cartografía reproducible

Natural Earth, dominio público según [Terms of Use](https://www.naturalearthdata.com/about/terms-of-use/). Datos exactos del release [v5.1.2](https://github.com/nvkelso/natural-earth-vector/tree/v5.1.2):

- `geojson/ne_110m_admin_0_countries.geojson`: SHA-256 `6866c877d39cba9c357620878839b336d569f8c662d3cfab4cb1dbe2d39c977f`.
- `geojson/ne_110m_admin_0_tiny_countries.geojson`: SHA-256 `753c4b167361f0f1223091d52f98aaddfb9101529eef263cc094057e43228c40`.
- `geojson/ne_50m_admin_0_tiny_countries.geojson`: SHA-256 `e44d2a67feed7fd0c74b4b2c0342ade1983c038e43e32acc461c82bfa6538009`.

`python script/build_tv_map.py countries.geojson tiny-110m.geojson tiny-50m.geojson config/tv/world.json` valida los hashes y proyecta los polígonos a coordenadas SVG locales equirectangulares de 1000×500; añade puntos cuando no hay un polígono del código. La versión incorporada contiene 238 áreas seleccionables, más dos figuras sin código. Los códigos y los nombres es/en proceden de Natural Earth, sin inferir soberanías ni incluir un servicio externo. No se necesita Python, una API de mapas o conexión para navegar por TV.

Las señales sin reproductor integrado quedan en una lista secundaria colapsada de sitios oficiales; el mapa destaca sólo áreas con reproductor configurado.
