# Criterios de diseño de Melotron

## Vocabulario del dominio y nombres

- Melotron es un reproductor y servidor multimedia. Su dominio es técnico: música, películas, series, álbumes, playlists, reproducción, sesiones, progreso, pistas, archivos, códecs y transcodificación. Los términos técnicos son apropiados cuando representan conceptos reales de ese dominio.
- Nombrá objetos y mensajes por el rol, responsabilidad o comportamiento que expresan en el dominio. Evitá nombres que dependan del mecanismo de implementación o validación (por ejemplo, `Verified` cuando verificar es sólo una condición interna). No inventes vocabulario de negocio ajeno al reproductor.
- Preferí diseño simple, colaboración entre objetos y mensajes que soliciten comportamiento (Tell, Don't Ask) antes que exponer estado para que otro objeto tome decisiones. Aplicá este criterio al diseñar o modificar código; no justifica renombres masivos ni refactors sin un problema concreto y pruebas.
