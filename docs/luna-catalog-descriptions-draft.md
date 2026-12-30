# Descripciones de saga y serie — borrador local

La descripción de saga explica el universo, su premisa y relaciones documentadas
entre obras, en hasta dos párrafos (máximo 900 caracteres; menos si no alcanza la
evidencia). La sinopsis breve de una serie contesta qué trata en 1–2 frases
(máximo 400 caracteres), sin opinión, spoilers, datos nuevos ni síntesis basada
sólo en conteos. No se copia el resumen de saga a sus series. No se redacta una
serie sin fuente documental suficiente.

## Proyección y almacenamiento

SeriesSynopsis usa la descripción original indexada, nunca una descripción
generada anterior. La nueva columna editorial_overview conserva únicamente
la síntesis vigente, firma de evidencia, identidad, modelo y procedencia local
más el estado de solicitud standalone. La fuente original y los overrides
manuales quedan intactos, incluida la opción manual vacía. La publicación
revalida bajo bloqueo la firma exacta; una lectura sólo muestra la versión
persistida. Si hay edición manual, identidad diferente o fuente insuficiente,
permanece la vista original/manual. Ante cambios suaves conserva la última
válida hasta nueva publicación. Sin snapshots históricos ni llamadas por GET.

CatalogSagaContextInput extiende en v2 una sola decisión editorial Luna:
preserva membresía, roles y portada verificados, amplía la descripción de saga
y permite incluir las sinopsis de series visibles explícitamente autorizadas.
El conjunto de respuestas de serie coincide con sus refs exactas, sin duplicados.
Si dos sagas del piloto comparten una serie, sólo una es su propietario editorial
determinista (menor identificador de saga). La publicación de saga y series se
realiza en una transacción; se revalida la firma de saga y cada serie bajo
bloqueo antes de escribir. Una falla de escritura revierte todo el conjunto.

El standalone de serie usa el mismo Luna mediante contrato cerrado compatible
con su propio inventario, no crea una saga artificial. Se solicita después de
importación completa o cambio manual relevante sólo para una colección del
piloto no cubierta por una saga autorizada. Si la firma ya se publicó o falló,
no se vuelve a solicitar automáticamente. Un nuevo contenido verificable es
una firma nueva. Token exacto y estado en editorial_overview impiden que un
resultado obsoleto sustituya a uno reciente. Sin jobs periódicos nuevos.

## Contratos y operación

El protocolo privado catalog_descriptions v2 admite saga o serie standalone
con esquemas separados, prompts fijos y validación de referencias, inventario,
longitud, portada y roles. El contrato saga_editorial v1 sigue intacto.
Un token v1 pendiente conserva su firma incluso si después se habilita v2;
termina con v1, sin forzar una nueva llamada. Los fallos no disparan otro turno.
La firma v2 incorpora evidencia material, no disponibilidad del caché de arte.

El piloto de descripciones requiere app MELOTRON_LUNA_CONTEXT_ENABLED=1 y
MELOTRON_LUNA_CONTEXT_PILOT con hasta tres refs saga:/collection: exactas,
además del socket de saga existente. El host requiere
MELOTRON_CODEX_LUNA_CONTEXT_VERIFIED=1 y MELOTRON_CODEX_LUNA_CONTEXT_PILOT
equivalente; rechaza refs no autorizadas antes de consumir presupuesto.
La política Luna fija exige cuenta ChatGPT, ambas ventanas conocidas bajo 80%,
créditos pagos cero, sin fallback ni retry incierto. Todos los flags nuevos
siguen apagados. No se modifica host real ni se activa generación. Cualquier
preview representa fixtures explícitos, no resultados de IA reales.
