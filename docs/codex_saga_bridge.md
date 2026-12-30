# Editorial de sagas con Codex App Server (opt-in)

El job de sagas usa únicamente el modelo Codex elegido para esta función; no hay fallback a Ollama ni a una API con cargo. Sin `MELOTRON_SAGA_CODEX_SOCKET` queda deshabilitado; con socket configurado pero no disponible, falla y no vuelve a llamar por sí solo. La curaduría y las agrupaciones locales no dependen de la inferencia.

En Bastión, el daemon Codex de la sesión ChatGPT del usuario proporciona un socket Unix privado. **No montes ese socket ni el directorio `~/.codex` en el contenedor de Rails.** El puente de host acepta únicamente inventarios acotados de sagas, recompone el mensaje fijo y valida la respuesta; no pasa instrucciones arbitrarias, herramientas, archivos, comandos ni llamadas RPC desde el contenedor. Es una conexión Unix de UID verificado, sin TCP, con directorio 0700 y socket 0600. El Dockerfile usa UID 1000; si el UID está mapeado de otra forma, falla cerrado. No relajes permisos para resolverlo.

Procedimiento manual, únicamente después de autorizar la instalación y confirmar que la cuenta ChatGPT tiene uso incluido disponible, sin créditos adicionales y con recarga automática desactivada:

1. Usar un checkout verificado de Melotron de la misma revisión que la imagen. Confirmar dependencias Ruby del checkout (incluye websocket-driver). La unidad de ejemplo usa `~/Code/melotron`; si se despliega desde otra ruta, cambiar `WorkingDirectory` explícitamente a esa revisión.
2. Crear `~/.config/melotron/codex-bridge.env` 0600, con sólo `MELOTRON_CODEX_ACCOUNT=<id de cuenta ChatGPT confirmada>` y `MELOTRON_CODEX_INCLUDED_VERIFIED=1`. No copiar credenciales, tokens, API keys ni archivos de autenticación. El guardia verifica el ID esperado, tipo ChatGPT, uso ordinario permitido, créditos cero, ausencia de límite alcanzado y uso inferior a 80% en **ambas ventanas** verificables. Un valor ausente, nulo, no numérico o fuera del límite rechaza el turno antes de abrir el hilo, sin reintento ni datos de cuenta en logs. El protocolo [Codex 0.180.0](https://github.com/openai/codex/blob/rust-v0.180.0/codex-rs/app-server-protocol/schema/typescript/v2/RateLimitSnapshot.ts) admite nulos en las ventanas, pero no los define como consumo cero. La decisión de bloquear es una política conservadora de Melotron. El indicador manual certifica la ausencia de recarga; no la modifica.
3. Instalar la unidad de usuario `deploy/systemd/melotron-codex-bridge.service` y habilitar/iniciar sólo con aprobación. Requiere `codex-remoto.service`; crea `$XDG_RUNTIME_DIR/melotron-codex-bridge`. Un socket preexistente causa rechazo de inicio: si quedó de una caída, comprobar que no existe ningún puente activo antes de retirar exclusivamente ese socket. No tocar el socket de Codex.
4. Añadir al próximo despliegue de Rails un montaje de **sólo ese directorio dedicado**, por ejemplo `--mount type=bind,src="$XDG_RUNTIME_DIR/melotron-codex-bridge",dst=/run/melotron-codex-bridge,readonly` y `-e MELOTRON_SAGA_CODEX_SOCKET=/run/melotron-codex-bridge/saga.sock`. No exponer puertos ni montar directorios de credenciales. El montaje de directorio mantiene visible el socket recreado; permisos privados permanecen. Deshabilitar la función quitando la variable del contenedor y detener la unidad si ya no se necesita.
5. Las pruebas de contrato usan fakes; hacer una única generación explícitamente autorizada en la saga de prueba antes de habilitar procesamiento normal. La conexión y los checks de cuenta no inician inferencia. El modelo es GPT-6 Luna, esfuerzo bajo y servicio normal, sin fallback; el protocolo Codex 0.180.0 garantiza que isolatedDynamicTools sin herramientas y environments vacío excluyen herramientas heredadas y entornos. Si la respuesta informa entornos, deben ser vacíos; cualquier evento de herramienta o comando invalida el turno; no se presume determinismo de la redacción ni compatibilidad de otra versión del protocolo. Se exige aislamiento de hilo efímero, modo sólo lectura, sin red, herramientas o entornos.

El servidor admite un solo trabajo simultáneo y limita hasta 20 intentos válidos por hora por proceso, sin reintentos automáticos. Los límites y el guardia de cupo se evalúan antes de iniciar inferencia; una falla tras iniciar un turno bloquea nuevas generaciones en el puente (se solicita una interrupción acotada si se conoce el ID del turno, no se cancela ningún otro; el turno anterior podría haber consumido cupo). No reiniciar ni reemplazar el puente para liberar el bloqueo: la reconciliación requiere el procedimiento de mantenimiento revisado descrito abajo. No se registran inventarios, textos, respuestas, identificadores personales ni detalles de cuenta. Los jobs de otras aplicaciones conservan sus propias políticas. Si no hay un endpoint activo o autorización verificable, el puente no inicia un turno.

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

### Recibo durable y migración de un bloqueo anterior (borrador local)

La integración de este código y el despliegue normal de la imagen Rails
pueden continuar sin instalar el código de host: mantener el
WorkingDirectory del servicio de puente fijado en su release anterior,
sin actualizar su unidad, archivo de entorno ni reiniciarlo. No invocar
script/melotron_codex_bridge.rb desde la imagen, ni copiar el árbol
de la imagen al checkout del host. El montaje existente sirve sólo el
socket del puente y no distribuye código al host. Comprobar que el
release y PID del servicio no cambiaron tras el despliegue Rails.
No se habilita ni reinicia automáticamente el puente existente. A partir de
este cambio, el proceso de host requiere `MELOTRON_CODEX_TURN_JOURNAL` con un
archivo **preexistente**, regular, privado (propietario UID del puente, sin
permisos de grupo/otros y directorio privado) situado en almacenamiento
persistente de host, **no** en el directorio RuntimeDirectory, el contenedor
Rails ni `~/.codex`. No se crea un archivo ausente; no hay RPC, script de
provisión, edición ni comando de desbloqueo. Su ausencia, corrupción,
concurrencia, intento pendiente o retención bloquean la admisión incluso
después de recrear un proceso. El diario se bloquea de forma exclusiva
durante toda la vida del puente y cada append se confirma con fsync.

El historial conserva una apertura revisada (`reviewed_start`, versión 1),
una intención durable antes de enviar `turn/start` (nonce, época del servidor,
ID de hilo efímero propio, digest del request), ACK del ID de turno exacto,
recibo `terminal` sólo con la notificación exacta `turn/completed`, y
`hold` en caso incierto, cooldown o excepción que exige revisión. La época
combina PID informado por `server/diagnostics`, ID de arranque del sistema y
start ticks del proceso. Una diferencia de época respecto de la apertura
revisada impide **cada** turno, aunque los turnos anteriores hayan terminado
correctamente y se haya recreado el puente. Una diferencia detectada persiste
un hold de revisión antes de abrir otro hilo. Resultados y prompts, cuentas, credenciales
y otros hilos no se escriben. Un ACK vacío de interrupción, tiempo transcurrido,
tokens o proceso vivo no constituyen un recibo terminal. Incluso un recibo
tardío tras un hold es evidencia, no permiso para liberarlo. Los estados
terminales distinguibles son completed/interrupted/failed; no se confunde
una falla terminal con una publicación exitosa.

El formato de apertura revisada exige dos observaciones separadas por al
menos dos y no más de treinta segundos del mismo epoch, active_turns=0,
queued_requests=0, pending_requests=0 e in_flight_requests=1 (sólo la
consulta de diagnóstico); cada observación incluye epoch y timestamp ISO8601. Se
requiere `admissions_paused_attested: true` expresamente. El campo
`historical` contiene el ID del intento previo y `outcome: "indeterminate"`
cuando no existe recibo (sólo una instalación verdaderamente nueva tiene
histórico nulo). Este formato **no crea** una prueba: el App Server compartido
no ofrece una operación atómica para congelar todas las admisiones de otros
clientes. Los contadores son observaciones globales locales, no prueba del
resultado de un turno efímero histórico ni de ausencia de trabajo futuro.

Para una migración bloqueada, un operador debe aprobar y lograr exclusión
efectiva de nuevas solicitudes (incluidos otros consumidores de ese mismo
App Server), sin cancelar hilos ajenos, repetir dos diagnósticos de epoch y
quiescencia durante esa exclusión, preservar el intento histórico fallido y
su métrica, y documentarlo como abandonado/indeterminado, **nunca** como
completed/interrupted sin identidad y recibo. Si no puede obtener exclusión
real, no debe migrar. No hay un mecanismo atómico documentado por el
servidor compartido de hoy para garantizar esa exclusión; por tanto dos
lecturas de cero por sí solas no permiten una activación ni una provisión segura. El puente conserva los registros y no puede liberar
un hold por este borrador. Una futura operación de mantenimiento explícita
y revisada deberá crear o reconciliar el diario sin borrar su evidencia;
no se ejecuta desde un job, al mergear, al desplegar ni por timeout.

Antes de activar cualquier trabajo posterior se mantiene la verificación
de cuenta y cupo incluidas, límites y cooldown actuales. Cualquier ventana
secundaria desconocida sigue rechazando inferencia en Director y relaciones
musicales locales; la excepción anterior expresamente autorizada para la
investigación general sigue limitada al contrato original y no se extiende.
No se reintenta automáticamente ningún intento histórico.
