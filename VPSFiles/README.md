# VPS Files

App de iOS para conectarte por SFTP a tu VPS y mover archivos.

## Qué hace
- Conecta con usuario y contraseña (se guarda en el Llavero del iPhone si quieres).
- Navega carpetas y muestra el tamaño de cada archivo.
- **Subir:** botón de la flecha hacia arriba. Puedes elegir varios archivos desde la app Archivos.
- **Descargar:** toca un archivo. Se guarda en *Archivos > En mi iPhone > VPS Files* y se abre el menú de compartir.
- **Deslizar a la izquierda:** borrar o renombrar (las carpetas solo se borran si están vacías).
- **Nueva carpeta:** botón de la carpeta con el signo +.

## Generar el .ipa (sin Mac)
1. Crea un repositorio en GitHub y sube todo el contenido de esta carpeta, incluida `.github/`.
2. Ve a la pestaña **Actions**. El workflow "Build IPA" se ejecuta solo con cada push a `main`, o puedes lanzarlo con **Run workflow**.
3. Cuando termine (unos 5 a 10 minutos), entra a la ejecución y descarga el artifact **VPSFiles-ipa**. Viene en un .zip, y adentro está `VPSFiles.ipa`.

## Instalar en el iPhone
1. En tu PC instala **Sideloadly** (o AltStore).
2. Conecta el iPhone por cable, arrastra `VPSFiles.ipa` y entra con tu Apple ID.
3. En el iPhone ve a *Ajustes > General > VPN y gestión de dispositivos*, confía en tu Apple ID y activa el *Modo de desarrollador* si te lo pide.
4. Con un Apple ID gratuito la app caduca a los 7 días; vuelve a instalarla con Sideloadly.

## Notas
- **Llave del servidor:** la app acepta cualquier llave de host (`.acceptAnything()`), así que no detecta un ataque de intermediario. Para uso personal está bien. Si quieres más seguridad, se puede fijar la huella de tu VPS.
- **Archivos grandes:** se cargan completos en memoria. Para archivos de varios GB habría que transferir por partes.
- Si tu VPS solo acepta llaves SSH (sin contraseña), falta agregar autenticación por llave.
