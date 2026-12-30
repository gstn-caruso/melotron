# Fondos contextuales de películas y sagas

El fondo describe una obra audiovisual, no un perfil ni un archivo de video.
Sol elige una de dos escenas aprobadas: neutral o feudal_japan (sólo si el inventario
confirma ese contexto de la obra). La paleta de la escena coincide con una familia
extraída del póster original: dusk, ocean, forest, amber, mono o burgundy. El CSS
renderiza una escena propia y limita contraste, fondo y controles; no acepta markup,
URLs, CSS ni nombres de archivo de un agente.

## Diseño persistente

CatalogWorkDesign conserva su misma identidad por obra/biblioteca/idioma. El fondo,
sin texto localizable, usa el plan canónico es. Una única columna posterior
poster_snapshot contiene digest, referencia de carátula, identidad, versión de
extracción y paleta. Los contratos v1 de tapa existentes siguen válidos. La
solicitud v2 incorpora poster_palette y la lista cerrada background_templates al inventario factual, y produce
variante, tapa y fondo en una llamada a Sol. Si ya existe una tapa publicada
válida, se conserva íntegramente su variante, tokens y archivo PNG, evitando
otro render. Los metadatos, correcciones manuales y archivos originales no se
alteran. El resultado se valida en ambos extremos del puente; el digest y la
identidad almacenados en el resultado se agregan localmente, no los decide el modelo.
Una escena específica sólo se admite con una afirmación positiva y explícita de
ambientación en la sinopsis original o curada (no por título, género, mención
aislada o texto editorial generado). En una saga, se requiere contexto explícito
de todas las obras independientes o descripción manual de la saga. Si la evidencia
no alcanza, el único fondo autorizado es neutral con la paleta del póster. Una
respuesta que intente elegir una escena conocida pero no autorizada se reduce a
neutral sin descartar la tapa ni pedir otra generación; al leer se comprueba que
la evidencia siga vigente utilizando sólo el catálogo persistido. No pretende
interpretar todas las ambientaciones posibles y preferirá neutral ante la duda.

El trabajo de preparación usa las carátulas manuales o la caché comercial local,
nunca una captura de video, descarga de proveedor ni una fuente nueva. Para saga
resuelve la carátula compartida con selección real y prioridad manual; si una
carátula de saga usa sidecar directo del NAS y no una copia verificada en caché,
no adivina desde otra imagen. La vista cruza la referencia realmente mostrada
con la referencia publicada: si preferencias ocultaron ese miembro, no muestra
un fondo incoherente. No se transmiten perfiles, rutas, píxeles, digests ni URLs.

La decodificación está limitada a formatos JPEG/PNG/WebP, tamaño y dimensiones
acotados, FFmpeg local sin red y plazo de proceso, 16×16 RGB. El clasificador
cuantiza ese pequeño raster; si el fingerprint no cambió no vuelve a decodificar.
La preparación y la generación comprueban disponibilidad, identidad y digest,
y el token de publicación evita resultados obsoletos. Si cambia el póster y
falla la nueva decisión, se conserva la publicación previa y el fondo vuelve
al género/neutral hasta encontrar una válida para la nueva evidencia. Un cambio
leve de metadatos conserva el último fondo válido mientras el póster coincide.
Las visitas no extraen paleta, encolan, descargan ni llaman agentes.

## Operación (deshabilitada por defecto)

El importador, actualización de metadatos manual y cambios de saga notifican sólo
obras incluidas en el piloto explícito existente de trabajos Sol (máximo 3 refs,
películas o sagas); no hay barrido global. Si hay una redacción Luna pendiente
de saga, se espera su resultado antes de diseñar. Si esa redacción falla, no se inicia automáticamente otro turno: el siguiente evento material de importación puede volver a evaluar la evidencia. La firma deduplica solicitudes
idénticas, y no hay repetición automática de intentos fallidos de la misma firma.
La preparación captura evidencia local; el job ya existente de diseño se mantiene
serializado para ambos contratos. No se agrega frecuencia periódica.

Además del puente host y modelo Rails explícitamente habilitados para refs
autorizadas, requiere MELOTRON_CATALOG_BACKGROUND_ENABLED=1. El worker vuelve a
comprobar autorización y el bridge mantiene Sol fijo, account ChatGPT verificado,
ambas ventanas numéricas bajo 80%, créditos pagados cero, sin fallback o retry
incierto. Ningún flag se modifica por desplegar o migrar. No activar sin autorización
explícita y verificar cuota incluida. La aprobación visual no es una orden de
inferencia masiva.
