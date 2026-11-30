# Actualizaciones dentro de la app

Especificación compartida por las tareas U1–U4. Si un brief contradice este
archivo, gana este archivo.

## Cómo lo hace NewPipe (referencia) y qué cambia en Aura

NewPipe (`NewVersionWorker.kt`, `ReleaseVersionUtil.kt`):

- Solo busca si la app instalada está firmada con **su** certificado (los builds de F-Droid o de desarrollo no reciben avisos).
- Pide `https://newpipe.net/api/data.json` (su propio JSON, no la API de GitHub), como máximo cada 6–72 h según la cabecera `Expires`.
- Compara `version_code` y muestra una **notificación**. Al tocarla, se abre la APK en el **navegador**; el usuario la descarga y la instala a mano.
- Está apagado por defecto y pide consentimiento la primera vez. En ajustes hay un botón «buscar ahora».

Aura conserva lo bueno (firma oficial, JSON propio, límite de frecuencia, búsqueda manual) y lleva el flujo **dentro de la app**:

1. Aviso con novedades.
2. Descarga con progreso.
3. Verificación SHA-256.
4. Instalador de Android (`PackageInstaller`), que actualiza conservando los datos.

**Por decisión del usuario, la búsqueda automática viene activada**, como máximo una vez cada 24 h, y se puede apagar en Ajustes.

## Flujo

```
inicio de la app ──(≥24 h desde la última consulta y autoCheck activo)──► GET version.json
        │                                                                     │
        ▼                                                                     ▼
 Ajustes › «Buscar actualizaciones» (manual, sin límite)        versionCode remoto > instalado ?
                                                                     │ sí              │ no
                                                                     ▼                 ▼
                                                    banner en Inicio + hoja    (manual: «Aura está al día»)
                                                                     │
                                                       «Actualizar» ─► descarga ─► SHA-256 ─► instalador
```

Solo en **Android** y solo si `isOfficialBuild` es `true`. En Linux, en las compilaciones debug y en cualquier APK firmada con otra clave, la búsqueda automática no hace nada, y la manual responde con el estado `notOfficial`.

## `version.json`

URL: **`https://aura-musica.vercel.app/version.json`** (el archivo vive en `website/version.json`).

```json
{
  "schema": 1,
  "versionName": "1.0.0",
  "versionCode": 1,
  "minSdk": 24,
  "publishedAt": "2026-11-27",
  "apk": {
    "url": "https://github.com/y0ner/aura_music/releases/download/v1.0.0/aura-music-v1.0.0-arm64.apk",
    "sha256": "5f5f164395293cf12aa6c8b5d89fbe8ab3941adb5026e646699e1dd1c0203370",
    "size": 22063661
  },
  "notes": {
    "es": ["Primera versión pública."],
    "en": ["First public release."]
  }
}
```

**Reglas del cliente:**

- `schema` distinto de 1, o falta algún campo obligatorio (`versionName`, `versionCode`, `apk.url`, `apk.sha256`, `apk.size`) → se ignora el aviso (error silencioso con `debugPrint`; la búsqueda manual muestra «No se pudo buscar actualizaciones»).
- `apk.url` debe ser `https://`.
- `minSdk` mayor que el SDK del teléfono → no se ofrece.

## Canal de plataforma `aura/update` (Kotlin ⇄ Dart)

`MethodChannel('aura/update')`, implementado en `MainActivity.kt`:

| Método | Argumentos | Devuelve |
| :--- | :--- | :--- |
| `getVersionCode` | — | `int` (`longVersionCode` de la app instalada) |
| `getVersionName` | — | `String` |
| `getSdkInt` | — | `int` (`Build.VERSION.SDK_INT`) |
| `isOfficialBuild` | — | `bool`: algún certificado firmante tiene el SHA-256 `A779B55E1E053BA613A0A224A618EF619DBDA06276265B3ACB8878540EF439D8` |
| `canInstallPackages` | — | `bool` (`packageManager.canRequestPackageInstalls()` en API 26+, `true` antes) |
| `openInstallPermissionSettings` | — | `null`: abre `Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES` para el paquete |
| `installApk` | `{"path": String}` | `String`: `"committed"` (sesión enviada), `"needs_permission"` o `"error:<mensaje>"` |

Después de `installApk`, Kotlin informa el resultado final llamando a Dart en el **mismo canal**:

- `invokeMethod("onInstallStatus", {"status": "success" | "cancelled" | "failure", "message": String?})`.
- Si el usuario confirma y la instalación sale bien, Android cierra la app y la abre con la versión nueva. `success` puede no llegar nunca.

## Estado guardado

En `<getApplicationSupportDirectory()>/update_state.json`:

```json
{"autoCheck": true, "lastCheck": "2026-11-29T10:00:00Z", "dismissedVersionCode": 2}
```

- `autoCheck`: por defecto `true`.
- `dismissedVersionCode`: el usuario tocó «Ahora no» en el banner de esa versión. El banner no vuelve para esa versión, pero la búsqueda manual y Ajustes sí la muestran.

## Estados (`UpdateStatus`)

`idle` · `checking` · `upToDate` · `available` · `downloading` (con progreso 0–1) · `verifying` · `readyToInstall` · `needsPermission` · `installing` · `notOfficial` · `error` (con mensaje para el usuario).

## Textos de la interfaz (español)

| Dónde | Texto |
| :--- | :--- |
| Banner | «Aura {versionName} disponible» · botón «Ver novedades» · tooltip «Ahora no» |
| Hoja | Título «Aura {versionName}», subtítulo «{MB} MB · publicada el {fecha}», lista de novedades, botón «Actualizar» |
| Descarga | «Descargando… {n} %» · «Verificando…» · «Abriendo el instalador…» |
| Permiso | «Para actualizar, permite que Aura instale aplicaciones. Solo se usa para sus propias actualizaciones.» · botón «Permitir» |
| Errores | «No se pudo descargar la actualización.» · «La descarga no coincide con la publicada; no se instaló.» · botón «Reintentar» |
| Ajustes | Interruptor «Buscar actualizaciones automáticamente» · fila «Buscar actualizaciones», con subtítulo «Versión {versionName}» |
| Manual | «Aura está al día» · «No se pudo buscar actualizaciones» · «Esta copia no es la oficial: descarga Aura desde aura-musica.vercel.app» |

## Publicar una versión (U3)

`tool/publicar_version.sh`:

1. Sube `version` en `pubspec.yaml` y escribe `fastlane/metadata/android/{es-ES,en-US}/changelogs/<versionCode>.txt`.
2. Compila y firma la APK.
3. Calcula el SHA-256.
4. Crea la release en GitHub.
5. **Después**, genera `website/version.json` y despliega la web.

El orden importa: el JSON nunca apunta a una APK que aún no existe.
