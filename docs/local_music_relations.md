# Música relacionada: biblioteca local

El agente Sol elige hasta cinco obras de la biblioteca, como máximo dos por
artista. El catálogo prepara un conjunto acotado de candidatos locales y
relaciones explícitas (artista, género, etiqueta, colaboradores y sello).
Sol selecciona las referencias y uno o dos argumentos observados. Una
coincidencia de persona sólo afirma identidad si el MBID efectivo coincide;
los nombres sin identidad pública se describen como coincidencias nominales
y no bastan por sí solos. Los homónimos con MBID distintos no se confunden. La
aplicación redacta hasta dos oraciones con esos argumentos: ningún título,
crédito o enlace inventado puede publicarse. No se usan estadísticas,
favoritos, escuchas, archivos, portadas, rutas de NAS ni búsquedas web.
Las recomendaciones externas mantienen su protocolo independiente, Sol
con razonamiento medium frente al low del modo local. La proyección
externa excluye identidades musicales exactas de toda la biblioteca
(incluso indisponibles), no títulos o nombres homónimos, y se actualiza
al leer los resultados persistidos sin generar otra investigación.

La vista usa únicamente la publicación persistida vigente para el álbum o
pista suelta. Se comprueba la identidad/evidencia y disponibilidad de la
semilla y de cada candidato; una relación obsoleta o inexistente queda
oculta. No se llama al modelo, se encola trabajo ni se reordena el catálogo
completo al visitar la ficha.

Las escrituras de metadatos relevantes y los cambios de música del
inventario señalan un trabajo diferido al commit. Un plan por referencia
coalesce actualizaciones pendientes y compara una huella estable de su
evidencia; un cambio irrelevante no genera otra inferencia. El recuperador
acotado comprueba planes pendientes/huellas de hasta tres referencias,
incluidas notificaciones perdidas. Un fallo de generación permanece
bloqueado hasta revisión; no se reintenta automáticamente. Se mantiene
el último resultado almacenado aunque esté oculto por evidencia obsoleta.

Activación inicialmente deshabilitada en ambos extremos. Aplicación:
`MELOTRON_LOCAL_MUSIC_RELATIONS_ENABLED=1`,
`MELOTRON_LOCAL_MUSIC_RELATIONS_SOCKET` ruta del socket privado,
`MELOTRON_LOCAL_MUSIC_RELATIONS_PILOT` hasta tres referencias
`collection:<id>` o `item:<id>`. Puente host: autorización explícita
`MELOTRON_CODEX_LOCAL_MUSIC_RELATIONS_VERIFIED=1`,
`MELOTRON_CODEX_LOCAL_MUSIC_RELATIONS_PILOT` misma lista.
No se habilita la política de ventana secundaria desconocida de la
investigación externa. Conserva la cuota estricta de la cuenta incluida,
los límites/lock del puente, sin herramientas dinámicas, entorno,
networkAccess ni sustitución de modelo. Una sesión incierta del puente
bloquea también este modo; reiniciar jamás prueba que terminó un turno.
