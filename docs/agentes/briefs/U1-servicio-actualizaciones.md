# Brief U1 · Servicio de actualizaciones (Dart)

- **Rama:** `feat/actualizaciones-servicio` · **Worktree:** `~/Desktop/Projects/worktrees/aura-act-servicio` · **Base:** `integracion/actualizaciones`
- **Lee primero:** `AGENTS.md` y **completo** `docs/actualizaciones/README.md`, que es la especificación: JSON, canal, estados y textos.
- **Objetivo:** un `UpdateService` (`ChangeNotifier`) que decide si hay una versión nueva, la descarga con progreso, verifica su SHA-256 y pide a Android que la instale. Debe poder probarse entero sin red ni Android.

## Contexto

- No existe nada de actualizaciones.
- La versión instalada, la firma oficial y la instalación vienen del canal `aura/update`. Otro agente lo implementa en Kotlin a la vez: **usa exactamente** los métodos y valores de la tabla de la especificación.
- Dependencias disponibles: `http` (usa `MockClient` de `package:http/testing.dart` en las pruebas), `crypto` (`~/.pub-cache/hosted/pub.dev/crypto-3.0.7/lib/`), `path_provider`. Patrón de estado persistente en JSON a imitar: `lib/services/library_state_store.dart` (`DirectoryProvider`, escritura atómica).
- La interfaz (banner, hoja, Ajustes) la hace **otra tarea después**: aquí no hay widgets.

## Archivos permitidos

- `lib/models/update_info.dart` (**nuevo**)
- `lib/services/update_platform.dart` (**nuevo**)
- `lib/services/update_service.dart` (**nuevo**)
- `test/update_info_test.dart` (**nuevo**)
- `test/update_service_test.dart` (**nuevo**)

## Qué hacer

1. **`update_info.dart`**:
   - `class UpdateInfo` (`versionName`, `versionCode`, `minSdk`, `publishedAt` (`DateTime?`), `apkUrl` (`Uri`), `sha256`, `size`, `notesEs`, `notesEn`).
   - `static UpdateInfo? tryParse(String body)`: aplica las reglas del cliente de la especificación y devuelve `null` si el JSON no es válido (con `debugPrint` del motivo). Exige que la URL sea `https` y que `sha256` tenga 64 caracteres hexadecimales.
   - `List<String> notesFor(String languageCode)`: español por defecto.
2. **`update_platform.dart`**:
   - `abstract class UpdatePlatform` con los 7 métodos del canal (`Future`s con tipos Dart: `installApk` devuelve `String`) y `set onInstallStatus(void Function(String status, String? message)?)`.
   - `class MethodChannelUpdatePlatform implements UpdatePlatform`, sobre `MethodChannel('aura/update')`. Atiende la llamada entrante `onInstallStatus` con `setMethodCallHandler`.
   - En plataformas distintas de Android: `isOfficialBuild` → `false`, y el resto no llama al canal.
3. **`update_service.dart`**:
   - **Constructor:** `UpdateService({required UpdatePlatform platform, http.Client? client, DirectoryProvider? stateDirectory, DirectoryProvider? downloadDirectory, Uri? manifestUri, DateTime Function()? now})`.
     - URL por defecto: la de la especificación.
     - `stateDirectory`: `getApplicationSupportDirectory()`.
     - `downloadDirectory`: `<getTemporaryDirectory()>/updates`.
   - **Getters:** `UpdateStatus status` (enum con los estados de la especificación), `UpdateInfo? available`, `double progress` (0–1), `String? errorMessage`, `bool autoCheck`, `String? installedVersionName`, `bool get showBanner` (hay versión disponible y no es `dismissedVersionCode`).
   - **`Future<void> load()`:** lee `update_state.json` (corrupto o ausente → valores por defecto, con `debugPrint`) y la versión instalada.
   - **`Future<void> checkOnStartup()`:**
     - no hace nada si `!autoCheck`, si no es la compilación oficial o si pasaron menos de 24 h desde `lastCheck`;
     - si no, consulta y guarda `lastCheck`;
     - los errores no cambian el estado visible a `error` (queda en `idle`).
   - **`Future<void> checkNow()`:** manual y sin límite. Termina en `upToDate`, `available`, `notOfficial` o `error` («No se pudo buscar actualizaciones»).
   - **Disponible** = `versionCode` remoto > instalado y `minSdk` ≤ `getSdkInt`.
   - **`Future<void> downloadAndInstall()`:**
     - descarga en streaming a `<downloadDirectory>/aura-<versionName>.apk`, actualizando `progress` (limitar `notifyListeners` a cambios ≥ 1 %), después de borrar las APK viejas de la carpeta;
     - pasa a `verifying` y compara el tamaño y el SHA-256 (hash por trozos con `crypto`, sin cargar todo en memoria). Si no coincide, borra el archivo y pasa a `error` con «La descarga no coincide con la publicada; no se instaló.»;
     - si `!canInstallPackages`, pasa a `needsPermission`;
     - si no, `installing` + `installApk`: `committed` → se queda en `installing`; `needs_permission` → `needsPermission`; `error:` → `error`.
   - **Otros métodos:** `openInstallPermissionSettings()`; `retryInstall()` (repite la instalación con el archivo ya verificado); `dismissBanner()` (guarda `dismissedVersionCode`); `setAutoCheck(bool)` (persiste).
   - **`onInstallStatus`:**
     - `cancelled` → `readyToInstall`, para poder reintentar;
     - `failure` → `error` con el mensaje;
     - `success` → `idle`.
   - Un fallo de red al descargar → `error` con «No se pudo descargar la actualización.» y se borra el archivo parcial.
4. **Pruebas.** Usa `MockClient`, una `FakeUpdatePlatform` en el archivo de prueba y directorios temporales. Casos:
   - **JSON:**
     - válido;
     - `schema` 2;
     - falta `sha256`;
     - URL `http:`;
     - `minSdk` mayor.
   - **`checkOnStartup`:**
     - con `lastCheck` de hace 1 h no hace ninguna petición; con 25 h sí;
     - con `autoCheck` en `false` no hace nada;
     - si no es oficial no hace nada.
   - **`checkNow`:** termina en `upToDate`, en `available` o en `error` (500 o red caída).
   - **Descarga:**
     - correcta → `installApk` recibe la ruta y el estado queda en `installing`;
     - con SHA distinto → `error` y el archivo borrado;
     - sin permiso → `needsPermission`, y luego `retryInstall()` llama a `installApk`.
   - **`dismissBanner`:** `showBanner` queda en `false` y se conserva tras crear otro servicio con el mismo directorio.

## Criterios de aceptación

- [ ] Todos los casos del paso 4 tienen su prueba.
- [ ] `grep -n "catch (_) {}\|TODO" lib/services/update_*.dart lib/models/update_info.dart` sin resultados.
- [ ] El SHA-256 se calcula por trozos: `grep -n "readAsBytes()" lib/services/update_service.dart` sin resultados.
- [ ] `flutter analyze --no-pub` sin problemas.

## Qué probará el humano

Lo prueba junto con la interfaz (U4), con una versión nueva publicada.
