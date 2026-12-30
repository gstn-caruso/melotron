# Borrador: descripciones de saga y serie

La descripción de saga tiene otro objetivo que la sinopsis breve de una serie.
La primera debe explicar, con la evidencia disponible, el universo, su premisa
y las relaciones documentadas entre obras, en hasta dos párrafos cortos
(máximo 900 caracteres; menos si no hay evidencia). La segunda contesta qué
trata esa serie en 1–2 frases, máximo 400 caracteres, sin opiniones, spoilers,
hechos nuevos ni una lista de conteos. No se copia el resumen de la saga a sus
series. No se introduce una descripción cuando la serie carece de fuente
documental suficiente.

## Proyección y almacenamiento

- SeriesSynopsis usa la descripción original ya indexada, no una descripción
  generada anterior. Conserva la fuente original y cualquier edición manual
  (incluida la elección de dejarla vacía). La nueva columna editorial_overview
  guarda únicamente la síntesis vigente, huella de identidad/evidencia, modelo
  y procedencia local. La publicación verifica la firma bajo bloqueo; la lectura
  no genera, consulta proveedores ni encola. Si hay una edición manual o la
  identidad no coincide, muestra el original/manual; si la evidencia cambia
  suavemente y todavía describe la misma serie, conserva la última válida.
- CatalogSagaContextInput es un borrador separado del contrato editorial v1:
  conserva la membresía y portada verificadas, aumenta el límite descriptivo
  a 900 e incluye sólo series visibles explícitamente seleccionadas (máximo
  tres refs de serie con fuente no vacía). La respuesta contiene sus textos
  en series_overviews, validados por referencia exacta, sin duplicados ni
  obras fuera de inventario. Una sola respuesta podría actualizar el resumen
  de saga y esas sinopsis; no se hace una segunda inferencia.

## Integración futura, todavía deshabilitada

Consolidar una versión nueva del protocolo privado Luna, compatible con el v1
(actual gpt-6-luna, breve y con huella sólo de membresía). El v2 tendrá el índice
de referencias opacas autorizado por app y host (saga y serie, máximo tres),
sin nuevas instrucciones, recursos, fuentes ni identificadores de perfil.
Los resultados de v1 pendientes se identifican por su firma v1 y terminan con
su contrato original; no cambiar esa firma por desplegar una nueva versión.
Para un nuevo ciclo contextual, incluir únicamente huellas de evidencia
relevantes. Validar respuesta y publicación bajo el mismo token, considerando
también cambios de identidad de series. Persistir el resumen de saga y las
sinopsis elegibles en una transacción, preservando la última publicación
válida si la evidencia o la respuesta fallan.

Standalone series necesitaría el mismo guardia y un contrato de entrada de
serie (sin fabricar una saga); sólo cuando exista fuente suficiente y un
ref piloto explícitamente aprobado. Si una saga autorizada ya incluye esa
serie, usar el resultado conjunto en lugar de crear otro job. En importación,
verificar huellas modificadas sólo dentro del piloto, sin barrido masivo.

Se mantiene la política de cuenta ChatGPT, ambas ventanas de cuota conocidas
bajo 80%, cero créditos pagos, sin modelos alternativos ni retries inciertos.
Este borrador no modifica puente, flags, jobs ni configuración; no hay ninguna
llamada real al modelo. Los ejemplos de preview deben identificarse como
fixtures. La prueba de pantalla publica exclusivamente datos ficticios.
