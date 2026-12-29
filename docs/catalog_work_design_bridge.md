# Puente Sol para tapas de obra o saga

El puente privado existente admite, además de los tipos de saga y portada,
un tipo versionado `work_design`. La aplicación no elige el modelo: el host
fija `gpt-6.2-sol`, esfuerzo low y servicio normal, con el mismo guardia de
cuenta ChatGPT, créditos cero, ambas ventanas verificadas, hilo aislado,
sin herramientas/red/entorno, sin fallback y sin reintento de turno incierto.

La referencia opaca de una obra (`item:…`, `collection:…`, `saga:…`) se usa
sólo para validar la autorización del piloto en el puente. No se transmite
al modelo, ni se transmiten rutas, archivos, perfiles, actividad, credenciales
o claves de fuente. La entrada es el idioma (es/en) y los hechos acotados
del catálogo compartido: título, tipo, año si existe, género/sinopsis/artista
si existen o una lista limitada de obras reales de la saga. El tipo de obra
debe corresponder al tipo de referencia.

La salida no tiene texto libre ni código: sólo `overview_variant` compact o
editorial y `cover` con tres tokens (palette/motif/typography) de listas
cerradas. No modifica el contenido factual de la ficha ni el cuerpo.
Un renderer local de plantillas confiables produce una imagen gráfica
original; el modelo de texto no genera fotos ni recibe archivos. Los
metadatos, carátulas originales y correcciones manuales permanecen intactos.

## Piloto privado (deshabilitado por defecto)

No se activa al migrar, integrar o desplegar. Sólo después de revisión,
release oficial exacta y autorización explícita, con ambas ventanas de cupo
verificables, se habilita el host independiente:

- `MELOTRON_CODEX_WORK_DESIGN_VERIFIED=1`
- `MELOTRON_CODEX_WORK_DESIGN_PILOT=item:12,collection:13,saga:14` (ejemplo
  sintético; máximo tres referencias exactas seleccionadas manualmente)

En Rails se requiere su propia habilitación y la misma lista explícita:

- `MELOTRON_WORK_DESIGN_ENABLED=1`
- `MELOTRON_WORK_DESIGN_SOCKET=/run/melotron-codex-bridge/saga.sock`
- `MELOTRON_WORK_DESIGN_PILOT=item:12,collection:13,saga:14` (ejemplo)

Se solicita sólo una obra con `melotron:work_design[item:12,es]`; repetir tras un cambio de identidad/metadatos produce otra firma. Las solicitudes de la misma firma no se regeneran; no hay barrido automático ni rotación mensual de tapas. Esto mantiene el piloto pequeño y explícito,

sin usar el flag de saga o el de Astra como permiso de trabajo Sol. El
host rechaza cualquier referencia ajena a su allowlist **antes** de consumir
el presupuesto compartido. Configuración inválida, más de tres referencias,
modelo incorrecto o cupo no verificable no abren un turno. La navegación no
genera ni encola diseños. No crear trabajos masivos, no activar o reintentar
una generación real de esta rama.
