# Portada editorial de biblioteca y secciones con Astra

La portada se diseña en un job y se guarda como un plan declarativo, separado
por fuente, superficie canónica, idioma y mes. Un cambio material de obras
indexadas solicita revisar únicamente las portadas afectadas. Navegar nunca
genera, encola ni consulta modelos: el renderer utiliza el último resultado
válido y conserva el acceso al catálogo completo. El catálogo original,
historial, favoritos, playlists personales y el bloque Seguir viendo no son
modificados por el modelo; esa información tampoco se envía.

Las superficies de alcance son Inicio (biblioteca completa), Películas,
Series, Anime, Documental, Música y Recitales. La proyección compartida elige
la ruta canónica por las carpetas realmente indexadas. Búsquedas, filtros,
orden personalizado, otras carpetas y vistas no canónicas siguen usando las
vistas normales.

El contrato permite únicamente ordenar hasta 12 estantes conocidos, cada uno
con hasta 12 obras referenciadas de sus propios candidatos (hasta 24
candidatos por estante, con títulos acotados); las variantes son
`standard`, `compact`, `featured_grid`. No se permite código, rutas, etiquetas
inventadas, HTML, CSS, URLs, IDs externos, herramientas o selección de modelo
por la aplicación. Las referencias a obras se vuelven a resolver dentro del
estante vigente antes de mostrarlas. Las secciones o elementos no elegidos
conservan su presentación normal y acceso al catálogo completo.

## Jobs y conservación

- Cada día se comprueba la huella acotada del mes actual (también recupera
  avisos de indexado perdidos); no reintenta el mismo contenido fallido. Las altas de películas, series, álbumes o videos relevantes
  producen una solicitud acotada a las superficies afectadas, tras commit del
  índice y al menos un minuto de debounce. Un nuevo episodio o pista dentro
  de una obra ya indexada no causa por sí solo una redacción.
- Huella del inventario y token de solicitud impiden duplicados y publicación
  tardía si cambian las obras. Dos superficies se ejecutan serialmente; la
  transacción no permanece abierta mientras responde el modelo.
- Recuperación de encolado acotada (tres intentos) sólo antes del turno.
  Un turno fallido, interrumpido o incierto no se reintenta automáticamente
  sobre la misma huella. La última portada válida queda disponible incluso
  si falló el mes siguiente.
- Astra fijo `gpt-6.3-astra`, esfuerzo medium, servicio normal. El puente
  existente valida cuenta, créditos cero, ambas ventanas numéricas por debajo
  del límite y no usa fallback. El tipo `section_design` tiene su propio
  esquema cerrado; no altera el protocolo de edición de sagas.

## Piloto explícito (deshabilitado por defecto)

La función nueva no se habilita al desplegar. Requiere aprobar y actualizar
el puente privado de host desde la release exacta (mismo directorio dedicado
RO, sin credenciales ni socket Codex directamente en Docker), con un flag de
opt-in separado `MELOTRON_CODEX_SECTION_DESIGN_VERIFIED=1` y lista host explícita
`MELOTRON_CODEX_SECTION_DESIGN_SURFACES=home,movies` (máximo dos, las mismas
autorizadas en Rails). El host rechaza las demás antes de consumir el
presupuesto compartido de intentos. El App Server
delega a Astra únicamente si el host lo autoriza y verifica cupo antes de
abrir el hilo. La configuración normal de edición de sagas no habilita
automáticamente diseño de secciones.

En el contenedor, sólo después de autorización y cupo verificado:

- `MELOTRON_SECTION_DESIGN_ENABLED=1`
- `MELOTRON_SECTION_DESIGN_SOCKET=/run/melotron-codex-bridge/saga.sock`
- `MELOTRON_SECTION_DESIGN_SURFACES=home,movies` (máximo dos superficies
  durante el piloto, sin consultas masivas; se puede escoger una sola)
- `MELOTRON_SECTION_DESIGN_LOCALE=es` (opcional, por defecto idioma de Rails)

El job `RequestCatalogSectionDesignsJob` inicia el primer diseño cuando
corresponda. Pruebas fakes, no inferencia real, no NAS, no credenciales. Si
alguna ventana de uso falta o el modelo no está disponible, queda la
presentación normal sin inferencia ni cargo adicional.
