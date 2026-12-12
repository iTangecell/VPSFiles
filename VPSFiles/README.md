# VPS Files 2.3

App de iOS (iOS 17 o superior) para administrar tus VPS desde el iPhone.

## Qué hace
- **Varios servidores:** guarda cada VPS con nombre, color, IP, puerto, usuario y contraseña (cifrada en el Llavero).
- **Archivos:** navega, busca, ordena, sube varios archivos a la vez con barra de progreso, descarga y comparte, renombra, crea carpetas y borra (las carpetas se borran con todo su contenido, previa confirmación). Mantén presionado o desliza un archivo para ver más opciones.
- **Comandos:** cada servidor tiene sus propios botones de comandos. Trae «Reiniciar VPS», disco, memoria y procesos, más plantillas (Nginx, Apache, Docker, PM2, actualizar paquetes, logs, puertos...). Arriba se muestra el estado del VPS: sistema, tiempo encendido, carga, RAM y disco.
- **Portapapeles:** guarda comandos con un apodo (y una nota opcional). Es común a todos tus servidores y también se abre desde la pantalla de inicio sin estar conectado. Toca para copiar, desliza a la derecha para ejecutarlo en el servidor conectado. En la Terminal aparecen como accesos rápidos, y puedes guardar cualquier comando con el botón del marcador o manteniendo presionado un resultado.
- **Terminal:** dos modos arriba de la pestaña.
  - **Interactiva:** una terminal real; funcionan nano, htop, vim, top y los programas que piden confirmación. Trae atajos (Ctrl+C, Ctrl+X, Ctrl+O, Esc, Tab).
  - **Comandos:** el modo anterior, con accesos rápidos e historial.
- **Widget «Estado del VPS»:** pantalla de inicio (pequeño y mediano) y pantalla bloqueada. Muestra si el servidor responde y en cuántos milisegundos; se revisa cada ~15 minutos. Para configurarlo: mantén presionado el widget › Editar widget › escribe el nombre, la IP y el puerto. No usa tu contraseña.

- **Editor de texto:** toca un archivo de texto (config, logs, scripts, .env…) para verlo y editarlo; «Guardar» lo escribe directo en el VPS.
- **Subir carpetas:** el botón de subir acepta archivos y carpetas completas (con subcarpetas). En iPad también puedes arrastrar y soltar.
- **Reconexión automática:** si la conexión se cae (por ejemplo, al volver a la app), se reconecta sola y reintenta. También puedes tocar el nombre del servidor y elegir «Reconectar».
- **Bloqueo con Face ID:** en Ajustes (engrane de la pantalla de inicio).

- **Logs en vivo, Servicios y Docker:** en la pestaña Comandos. Los logs se actualizan en tiempo real (tail -f, journalctl -f, docker logs -f) con filtro y colores para errores. Servicios y Docker muestran el estado de cada uno con botones para iniciar, detener, reiniciar y ver sus logs.
- **Archivos:** vista previa de imágenes, PDF, videos y documentos; copiar y mover entre carpetas (o varios a la vez con «Seleccionar»); comprimir en .zip o .tar.gz y descomprimir; cambiar permisos con interruptores.
- **Siri y Atajos:** acciones «Ejecutar comando guardado», «Estado del VPS» y «Reiniciar VPS». Desde la app Atajos puedes agregarlas a la pantalla de inicio. Requieren la contraseña guardada y que el iPhone esté desbloqueado.

## Opciones de cada comando
- **Ejecutar como administrador:** si entras como root se ejecuta directo; si no, usa `sudo` sin contraseña (requiere NOPASSWD en sudoers).
- **Pedir confirmación:** muestra un aviso antes de ejecutar.
- **Cierra la conexión:** para reiniciar o apagar. Se lanza en segundo plano a los 2 segundos y la app se desconecta.

## Compilar
Codemagic usa el `codemagic.yaml` de la raíz del repositorio (workflow **Build IPA**). El .ipa sale en *Artifacts*.

## Notas
- La app acepta la llave de cualquier servidor (no verifica la huella del host).
- Solo autenticación con contraseña.
