# Criterios de diseño de Melotron

## Vocabulario del dominio y nombres

- Melotron es un reproductor y servidor multimedia. Su dominio es técnico: música, películas, series, álbumes, playlists, reproducción, sesiones, progreso, pistas, archivos, códecs y transcodificación. Los términos técnicos son apropiados cuando representan conceptos reales de ese dominio.
- Nombrá objetos y mensajes por el rol, responsabilidad o comportamiento que expresan en el dominio. Evitá nombres que dependan del mecanismo de implementación o validación (por ejemplo, `Verified` cuando verificar es sólo una condición interna). No inventes vocabulario de negocio ajeno al reproductor.
- Preferí diseño simple, colaboración entre objetos y mensajes que soliciten comportamiento (Tell, Don't Ask) antes que exponer estado para que otro objeto tome decisiones. Aplicá este criterio al diseñar o modificar código; no justifica renombres masivos ni refactors sin un problema concreto y pruebas.

## Invariante de persistencia

- El catálogo y sus fichas técnicas son reconstruibles a partir de los archivos y metadatos disponibles. Reindexar no debe borrar ni recrear indiscriminadamente registros con identidad estable.
- Los datos de usuario (perfiles e identidad, historial de reproducción y posición, escuchas y tiempo consumido, favoritos, ratings, comentarios, preferencias y playlists con su orden) son durables. No se eliminan ni se reinician por cambios de estructura, reindexados o despliegues.
- Conservar IDs y referencias de esos datos. Si una migración requiere cambiar identidades, diseñar y verificar correspondencia, backup/restauración y pruebas de no pérdida antes de aplicarla. No destruir datos de usuario sin autorización explícita.
