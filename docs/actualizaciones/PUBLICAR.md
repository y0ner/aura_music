# Publicar una nueva versión de Aura Music

Guía para publicar una release oficial de Android, actualizar `website/version.json` y desplegar la web sin romper las instalaciones existentes.

## Requisitos previos

- Estar en la rama `main` actualizada (`git pull origin main`) y sin cambios pendientes en el árbol de trabajo.
- Tener instalado en el entorno: `flutter`, `dart`, `git`, `gh` (sesión iniciada), `vercel` (sesión iniciada en `website/`), `python3`, `curl`, `sha256sum` y `apksigner` (`$HOME/Android/Sdk/build-tools/*/apksigner`).
- Tener configurado `android/key.properties` apuntando al keystore oficial cuyo certificado tiene SHA-256:
  `A779B55E1E053BA613A0A224A618EF619DBDA06276265B3ACB8878540EF439D8`.

## Los 5 pasos para publicar una versión

### 1. Subir la versión en `pubspec.yaml`

Edita la línea `version:` en `pubspec.yaml` con el formato `X.Y.Z+N` (por ejemplo, `1.1.0+2`):

- `X.Y.Z` es el `versionName` visible para el usuario.
- `+N` es el `versionCode` entero. **Debe aumentar siempre**: tanto Android como el servicio de actualizaciones de Aura comparan `versionCode` para detectar versiones nuevas.

### 2. Escribir los changelogs de la versión

Crea los dos archivos de notas correspondientes al nuevo `versionCode` (`<N>`):

- `fastlane/metadata/android/es-ES/changelogs/<N>.txt`
- `fastlane/metadata/android/en-US/changelogs/<N>.txt`

Reglas de formato:

- Una novedad por línea (las viñetas `- ` o `• ` al inicio se limpian automáticamente al generar `website/version.json`).
- Máximo 500 caracteres por archivo (límite de tienda).
- Haz commit de `pubspec.yaml` y de ambos changelogs en `main` (vía PR desde `dev`) antes de ejecutar el script.

### 3. Ejecutar el script de publicación

Primero prueba todo el flujo sin publicar nada externo usando `--dry-run`:

```bash
./tool/publicar_version.sh --dry-run
```

Revisa que la compilación, la verificación del certificado con `apksigner`, las notas generadas y el `version.json` sean correctos. Luego ejecuta la publicación real:

```bash
./tool/publicar_version.sh
```

El script ejecuta en orden estricto:

1. Comprueba árbol limpio, rama `main` y ausencia del tag `v<name>` en el remoto.
2. Lee `versionName+versionCode` de `pubspec.yaml` y exige los changelogs `es-ES` y `en-US`.
3. Compila `flutter build apk --release --target-platform android-arm64`, verifica con `apksigner` que la firma coincida con el certificado oficial, asegura `dist/` en `.gitignore` (con su propio commit si faltaba) y copia la APK a `dist/aura-music-v<name>-arm64.apk`.
4. Calcula `sha256sum` y tamaño en bytes, genera las notas siguiendo la plantilla de abajo y crea la release `v<name>` en GitHub (`gh release create ... --latest`).
5. Verifica con `curl -sIL` que la URL pública de descarga de GitHub responda `200`.
6. **Solo después de confirmar que la APK ya existe**, genera `website/version.json` con `dart run tool/version_json.dart`, crea el commit `chore(release): version.json <name>`, hace `git push origin main` y despliega la web con `(cd website && vercel deploy --prod --yes)`.
7. Verifica que `https://aura-musica.vercel.app/version.json` ya responda con el `versionCode` nuevo.

### 4. Verificar en el teléfono

- Abre una versión anterior instalada con la firma oficial (por ejemplo, la `1.0.0`).
- Ve a **Ajustes › Buscar actualizaciones** (o abre la app si ya pasó el intervalo de 24 h) y comprueba que aparece la nueva versión con sus novedades.
- Descarga, verifica e instala la actualización: la app debe reabrir en la versión nueva conservando *Me gusta*, historial y playlists.
- Comprueba también en `https://aura-musica.vercel.app` que la versión, fecha, tamaño, enlace de descarga y `SHA-256 del archivo` se actualizaron correctamente.

### 5. Actualizar `CHANGELOG.md`

Documenta la nueva versión en `CHANGELOG.md` siguiendo el formato [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) (incluyendo el enlace de comparación `[X.Y.Z]` al final del archivo). Si prefieres que `CHANGELOG.md` ya quede incluido en el tag de la versión, puedes actualizarlo junto con el paso 1 antes de fusionar a `main`.

---

## Plantilla de notas de la release

Es el formato de la release `v1.0.0` adaptado a cada versión y generado automáticamente por `tool/publicar_version.sh`:

```markdown
<p align="center"><img src="https://raw.githubusercontent.com/y0ner/aura_music/main/fastlane/metadata/android/en-US/images/featureGraphic.png" width="640" alt="Aura Music"></p>

**Aura Music <versionName>** — Offline folder-based music player for Android.

## Download

👉 **[aura-music-v<versionName>-arm64.apk](https://github.com/y0ner/aura_music/releases/download/v<versionName>/aura-music-v<versionName>-arm64.apk)** (<sizeMB> MB · Android 7.0+ · arm64)

Open the file on your phone and allow installation from your browser or file manager if Android asks.

## What's new

- <novedad 1 en inglés>
- <novedad 2 en inglés>

Full list: [CHANGELOG.md](https://github.com/y0ner/aura_music/blob/main/CHANGELOG.md) · Website: https://aura-musica.vercel.app

## Verify the APK

```text
Signing certificate: CN=Aura Music, OU=y0ner, C=CO
Certificate SHA-256: A7:79:B5:5E:1E:05:3B:A6:13:A0:A2:24:A6:18:EF:61:9D:BD:A0:62:76:26:5B:3A:CB:88:78:54:0E:F4:39:D8
APK file SHA-256:    <sha256>
```

---

**Español:**

- <novedad 1 en español>
- <novedad 2 en español>
```

---

## Qué hacer si algo falla a mitad del proceso

| Punto donde falló | Estado real | Cómo recuperarse |
| :--- | :--- | :--- |
| **Antes de crear la release** (árbol sucio, rama distinta de `main`, falta un changelog o firma no oficial) | No se creó tag, release ni cambios en `version.json`. | Corrige el problema (p. ej. revisa `android/key.properties` o haz commit pendiente) y vuelve a ejecutar `./tool/publicar_version.sh`. |
| **Falla `curl -sIL` tras `gh release create`** | La release `v<name>` existe en GitHub, pero `website/version.json` aún apunta a la versión anterior (las apps no ven la rota). | Comprueba en GitHub Releases que `aura-music-v<name>-arm64.apk` esté adjunta y descargable. Luego sigue el siguiente caso para publicar `version.json`. |
| **La release existe, pero falló el commit/push o `vercel deploy`** | La APK está publicada en GitHub, pero la web y `version.json` siguen en la versión anterior. | No repitas todo el script. Genera `website/version.json` con el artefacto de `dist/` y despliega solo el paso final (ver comandos abajo). |
| **Falló la verificación final de `https://aura-musica.vercel.app/version.json`** | Probablemente `vercel deploy` falló por sesión expirada o propagación lenta en caché. | Revisa `vercel whoami` (ejecuta `vercel login` si hace falta), corre `(cd website && vercel deploy --prod --yes)` y verifica con `curl -fsSL https://aura-musica.vercel.app/version.json`. |
| **Se publicó una APK con firma equivocada (antes de desplegar `version.json`)** | Existe una release errónea en GitHub, pero las apps aún no la han visto. | Borra la release y el tag (`gh release delete v<name> --yes && git push origin :refs/tags/v<name>`), corrige la firma y vuelve a correr `./tool/publicar_version.sh`. |

### Reanudar solo el último paso (`version.json` + web)

Si `dist/aura-music-v<name>-arm64.apk` y la release `v<name>` ya existen en GitHub:

```bash
NAME="<name>"
CODE="<code>"
SHA256="$(sha256sum "dist/aura-music-v${NAME}-arm64.apk" | awk '{print $1}')"
SIZE="$(wc -c < "dist/aura-music-v${NAME}-arm64.apk" | tr -d '[:space:]')"
DATE="$(date +%Y-%m-%d)"
URL="https://github.com/y0ner/aura_music/releases/download/v${NAME}/aura-music-v${NAME}-arm64.apk"

dart run tool/version_json.dart \
  --name "$NAME" \
  --code "$CODE" \
  --min-sdk 24 \
  --date "$DATE" \
  --url "$URL" \
  --sha256 "$SHA256" \
  --size "$SIZE" \
  --notes-es "fastlane/metadata/android/es-ES/changelogs/${CODE}.txt" \
  --notes-en "fastlane/metadata/android/en-US/changelogs/${CODE}.txt" > website/version.json

git add website/version.json
git commit -m "chore(release): version.json ${NAME}"
git push origin main
(cd website && vercel deploy --prod --yes)
curl -fsSL https://aura-musica.vercel.app/version.json
```
