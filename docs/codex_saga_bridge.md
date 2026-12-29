# Editorial de sagas con Codex App Server (opt-in)

El job de sagas usa únicamente el modelo Codex elegido para esta función; no hay fallback a Ollama ni a una API con cargo. Sin `MELOTRON_SAGA_CODEX_SOCKET` queda deshabilitado; con socket configurado pero no disponible, falla y no vuelve a llamar por sí solo. La curaduría y las agrupaciones locales no dependen de la inferencia.

En Bastión, el daemon Codex de la sesión ChatGPT del usuario proporciona un socket Unix privado. **No montes ese socket ni el directorio `~/.codex` en el contenedor de Rails.** El puente de host acepta únicamente inventarios acotados de sagas, recompone el mensaje fijo y valida la respuesta; no pasa instrucciones arbitrarias, herramientas, archivos, comandos ni llamadas RPC desde el contenedor. Es una conexión Unix de UID verificado, sin TCP, con directorio 0700 y socket 0600. El Dockerfile usa UID 1000; si el UID está mapeado de otra forma, falla cerrado. No relajes permisos para resolverlo.

Procedimiento manual, únicamente después de autorizar la instalación y confirmar que la cuenta ChatGPT tiene uso incluido disponible, sin créditos adicionales y con recarga automática desactivada:

1. Usar un checkout verificado de Melotron de la misma revisión que la imagen. Confirmar dependencias Ruby del checkout (incluye websocket-driver). La unidad de ejemplo usa `~/Code/melotron`; si se despliega desde otra ruta, cambiar `WorkingDirectory` explícitamente a esa revisión.
2. Crear `~/.config/melotron/codex-bridge.env` 0600, con sólo `MELOTRON_CODEX_ACCOUNT=<id de cuenta ChatGPT confirmada>` y `MELOTRON_CODEX_INCLUDED_VERIFIED=1`. No copiar credenciales, tokens, API keys ni archivos de autenticación. El guardia verifica el ID esperado, tipo ChatGPT, uso ordinario permitido, créditos cero, ausencia de límite alcanzado y uso inferior a 80% en **ambas ventanas** verificables. Un valor ausente, nulo, no numérico o fuera del límite rechaza el turno antes de abrir el hilo, sin reintento ni datos de cuenta en logs. El protocolo [Codex 0.180.0](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/app-server-protocol/schema/typescript/v2/RateLimitSnapshot.ts) admite nulos en las ventanas, pero no los define como consumo cero. La decisión de bloquear es una política conservadora de Melotron. El indicador manual certifica la ausencia de recarga; no la modifica.
3. Instalar la unidad de usuario `deploy/systemd/melotron-codex-bridge.service` y habilitar/iniciar sólo con aprobación. Requiere `codex-remoto.service`; crea `$XDG_RUNTIME_DIR/melotron-codex-bridge`. Un socket preexistente causa rechazo de inicio: si quedó de una caída, comprobar que no existe ningún puente activo antes de retirar exclusivamente ese socket. No tocar el socket de Codex.
4. Añadir al próximo despliegue de Rails un montaje de **sólo ese directorio dedicado**, por ejemplo `--mount type=bind,src="$XDG_RUNTIME_DIR/melotron-codex-bridge",dst=/run/melotron-codex-bridge,readonly` y `-e MELOTRON_SAGA_CODEX_SOCKET=/run/melotron-codex-bridge/saga.sock`. No exponer puertos ni montar directorios de credenciales. El montaje de directorio mantiene visible el socket recreado; permisos privados permanecen. Deshabilitar la función quitando la variable del contenedor y detener la unidad si ya no se necesita.
5. Las pruebas de contrato usan fakes; hacer una única generación explícitamente autorizada en la saga de prueba antes de habilitar procesamiento normal. La conexión y los checks de cuenta no inician inferencia. El modelo es GPT-6 Luna, esfuerzo bajo y servicio normal, sin fallback; el protocolo Codex 0.180.0 garantiza que isolatedDynamicTools sin herramientas y environments vacío excluyen herramientas heredadas y entornos. Si la respuesta informa entornos, deben ser vacíos; cualquier evento de herramienta o comando invalida el turno; no se presume determinismo de la redacción ni compatibilidad de otra versión del protocolo. Se exige aislamiento de hilo efímero, modo sólo lectura, sin red, herramientas o entornos.

El servidor admite un solo trabajo simultáneo y limita hasta 20 intentos válidos por hora por proceso, sin reintentos automáticos. Los límites y el guardia de cupo se evalúan antes de iniciar inferencia; una falla tras iniciar un turno bloquea nuevas generaciones en el puente hasta revisión y reinicio explícitos (se solicita una interrupción acotada si se conoce el ID del turno, no se cancela ningún otro; el turno anterior podría haber consumido cupo). Antes de reiniciar comprobá que no quede un turno activo. No se registran inventarios, textos, respuestas, identificadores personales ni detalles de cuenta. Los jobs de otras aplicaciones conservan sus propias políticas. Si no hay un endpoint activo o autorización verificable, el puente no inicia un turno.

Las acciones de instalación, montaje, configuración, arranque e inferencia no se ejecutan al migrar ni integrar el PR.


## Actualización del servicio de host

Una imagen Rails nueva no actualiza el puente que se ejecuta en el host. Con
autorización, después de verificar una release oficial y su SHA exacto, preparar
un checkout inmutable separado para esa revisión y comprobar dependencias.
Pausar solicitudes de edición, confirmar que no hay trabajos editoriales
pendientes/en curso ni un turno incierto, detener únicamente el servicio de
Melotron, conservar su configuración privada y el directorio del socket
dedicado, cambiar el WorkingDirectory del servicio al checkout revisado y
arrancarlo mediante la unidad aprobada. No copiar credenciales ni montar el
socket Codex. Verificar servicio, permisos y rechazo de solicitudes inválidas;
la lectura de cuenta/cupo no abre un turno. No iniciar inferencia mientras
alguna ventana no sea verificable. En caso de fallo mantener el puente
detenido, con el catálogo disponible; no restaurar una versión del guardia
que pueda interpretar una ventana desconocida como autorizada.
