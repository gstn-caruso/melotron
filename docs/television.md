# TV

La sección TV es independiente de los archivos multimedia de la biblioteca. El mapa local muestra áreas con señales configuradas y la selección actual. El selector nativo y su botón permiten elegir también con teclado, mando o sin JavaScript; las áreas diminutas incorporan puntos de referencia. Las fronteras sirven para navegación, no expresan una posición sobre soberanía. La lista inicial es un directorio pequeño de páginas oficiales de emisión, no un inventario global ni una comprobación de que las señales estén reproduciéndose ahora.

## Fuentes oficiales del directorio inicial

Los enlaces se comprobaban como páginas públicas de emisión el 30/12/2026 ART, sin descargar ni reproducir el contenido:

- Argentina: [Canal 7](https://www.canal7.com.ar/vivo), [TN](https://tn.com.ar/envivo/24hs/), [C5N](https://www.c5n.com/vivo).
- Brasil: [TV Brasil](https://tvbrasil.ebc.com.br/webtv/).
- Chile: [TVN](https://www.tvn.cl/en-vivo), [TV Chile](https://www.tvn.cl/tvchile), [NTV](https://www.tvn.cl/senal-ntv).
- México: [Canal Once](https://www.canalonce.mx/en-vivo).
- España: [La 1 / RTVE Play](https://www.rtve.es/play/videos/directo/la-1/).
- Alemania: [Das Erste / ARD](https://www.ardmediathek.de/live).
- Qatar: [Al Jazeera English](https://www.aljazeera.com/video/live).

Algunos programas o territorios pueden tener restricciones. Las páginas se abren sólo al pulsar su enlace. No se extrajeron URLs internas de reproductores, tokens, manifestos ni segmentos. El directorio incorporado no contiene señales IPTV directas sin autorización comprobada.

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

Se aceptan URLs HTTPS públicas sin credenciales, query, fragmento o puerto alternativo, con formato directo HLS (.m3u8), MP4 o WebM. No poner tokens, credenciales, identificadores secretos ni URLs de acceso privado en el archivo: sus señales se presentan a todos los perfiles de Melotron. Para ampliar un enlace incluido inicialmente, conservar país, nombre y URL oficial exactos. Los registros inválidos se omiten y se indica el problema sin imprimir sus valores; el archivo inexistente es normal.

El reproductor nativo del navegador sólo se activa al pulsar «Ver señal», sin proxy, grabación, transcodificación, historial ni media requests al cargar la página. Libera la fuente al detenerse o navegar. HLS depende de soporte nativo de cada navegador; si no lo admite, queda el enlace oficial. No se eluden DRM, bloqueos regionales ni autentificaciones de proveedores. La configuración no importa listas de terceros ni instala un job.

## Cartografía reproducible

Natural Earth, dominio público según [Terms of Use](https://www.naturalearthdata.com/about/terms-of-use/). Datos exactos del release [v5.1.2](https://github.com/nvkelso/natural-earth-vector/tree/v5.1.2):

- `geojson/ne_110m_admin_0_countries.geojson`: SHA-256 `6866c877d39cba9c357620878839b336d569f8c662d3cfab4cb1dbe2d39c977f`.
- `geojson/ne_110m_admin_0_tiny_countries.geojson`: SHA-256 `753c4b167361f0f1223091d52f98aaddfb9101529eef263cc094057e43228c40`.
- `geojson/ne_50m_admin_0_tiny_countries.geojson`: SHA-256 `e44d2a67feed7fd0c74b4b2c0342ade1983c038e43e32acc461c82bfa6538009`.

`python script/build_tv_map.py countries.geojson tiny-110m.geojson tiny-50m.geojson config/tv/world.json` valida los hashes y proyecta los polígonos a coordenadas SVG locales equirectangulares de 1000×500; añade puntos cuando no hay un polígono del código. La versión incorporada contiene 238 áreas seleccionables, más dos figuras sin código. Los códigos y los nombres es/en proceden de Natural Earth, sin inferir soberanías ni incluir un servicio externo. No se necesita Python, una API de mapas o conexión para navegar por TV.
