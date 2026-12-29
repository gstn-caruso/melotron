# Pertenencia a sagas por metadatos

Las carpetas explícitas y las decisiones humanas existentes conservan su función.
En la fase de incorporación se verifica, sin IA, si dos o más obras audiovisuales
distintas comparten una relación de franquicia documentada. La pantalla lee
membresías persistidas, no consulta proveedores desde GET.

* Un set NFO de Kodi es una declaración local explícita (`<movie><set><name>…`),
  no una coincidencia entre nombres de películas. Se respeta como decisión local.
* Wikidata: `P8345` con destino de tipo franquicia de medios (Q196600); en ausencia
  de esa propiedad, `P179` con destino de tipo serie de películas (Q24856).
  Se conserva el identificador Q y la etiqueta. La obra local debe tener una
  identidad IMDb actual que coincida con la devuelta por Wikidata. No se infiere
  identidad por parecido, reparto, palabras del título, género ni popularidad.
* Dos grupos competidores, identidades duplicadas, relaciones ambiguas y grupos
  demasiado grandes quedan sin asignación automática. Una saga ya guardada
  conserva ID, título y decisiones. Para identificar una saga de carpeta con una
  franquicia se requieren al menos dos obras compartidas; no se fusionan sagas.
* Cambios de evidencia retiran solamente membresías automáticas derivadas de
  esta relación; nunca quitan decisiones incluidas/excluidas, registros de medios,
  archivos o membresías de carpeta. Las fichas manuales conservan sus valores.

El editor Codex existente sólo recibe **obras previamente verificadas**. El
detector es un job de datos, no usa el modelo para inventar relaciones. El
inventario editorial permite dos nuevos tipos fijos de procedencia:
`verified_wikidata_franchise` (película o serie) y `declared_nfo_movie_set`
(sólo película). La aplicación comprueba el formato exacto de la evidencia
persistida antes de traducirla; no envía IDs Q, hashes de sets NFO ni etiquetas
locales como evidencia. El puente valida sólo los tipos y roles permitidos. Al
incorporar nuevos metadatos se solicita edición sólo si cambió la composición.
No se amplía el contrato del puente ni se toca la política de cupo.

## Inicialización segura

Después de integrar la migración aditiva y desplegar, inspeccionar con el job de
lectura:

```sh
bin/rails 'melotron:saga_relationships[preview,50]'
bin/rails 'melotron:saga_relationships[preview,50,movie:123]'
```

Devuelve cantidad inspeccionada, candidatas con evidencia válida y grupos
candidatos **en esa página** (no totales globales; pueden repetirse entre
páginas). Una candidata no implica franquicia confirmada. No consulta el NAS,
Wikidata, IMDb ni genera miniaturas o texto.

Con autorización de backfill, ejecutar:

```sh
bin/rails 'melotron:saga_relationships[apply]'
```

El job toma páginas de 50 obras, utiliza sólo metadatos ya persistidos y
continúa hasta agotarlas; los grupos no afectados no se modifican. No encola
redacción editorial, no reindexa ni modifica medios. Es idempotente. Un fallo
interrumpido puede volver a iniciarse sin duplicar sagas ni cambiar decisiones.

Las versiones anteriores no extraían estos campos de Wikidata/NFO. Por eso
este backfill puede no descubrir ninguna obra adicional si no hay evidencias
persistidas. Los próximos ciclos normales de importación de metadatos o
indexado NFO podrán aportar nuevos datos; no se fuerza una consulta masiva,
ni se promete agrupar obras sin evidencia.

Referencias de los contratos de datos:
- [Kodi: Movie sets](https://kodi.wiki/view/Movie_sets)
- [Wikidata: P8345, media franchise](https://www.wikidata.org/wiki/Property:P8345)
- [Wikidata: P179, part of the series](https://www.wikidata.org/wiki/Property:P179)

## Enriquecimiento inicial acotado, opcional

Si la vista previa no encuentra relaciones, se puede autorizar una tanda
específica de Wikidata (sin solicitar sinopsis, créditos, imágenes ni IA):

```sh
bin/rails 'melotron:saga_relationships[enrich,20]'
bin/rails 'melotron:saga_relationships[enrich,20,movie:123]'
```

Máximo 20 obras por ejecución, un SPARQL sobre IDs IMDb públicos válidos y las
dos propiedades tipadas, una pausa global mínima de 60 segundos incluso ante
fallo. No hay reintentos automáticos ni encadenamiento de consultas. Una
respuesta incompleta detiene la tanda: no se publica cursor. Una falla de
escritura revierte toda la tanda (instantáneas y pertenencias en una transacción
posterior a HTTP); el intervalo de espera del intento sigue persistido, sin
reintento inmediato. Se registra una
instantánea dedicada `wikidata_franchise`, sin modificar frescura ni contenido
del resto de metadatos. Las relaciones ya confirmadas no se vuelven a
consultar ni se borran por una búsqueda vacía. Sólo se asocian IDs con evidencia
válida; una ausencia no autoriza usar similitud. No encola redacción editorial.
Wikidata aporta el ID Q atribuido (CC0); el sistema conserva la procedencia y
puede reconstruir su URL oficial.
