# Brief U4 · Interfaz de actualizaciones: banner, hoja y Ajustes

- **Rama:** `feat/actualizaciones-interfaz` · **Worktree:** `~/Desktop/Projects/worktrees/aura-act-interfaz` · **Base:** `integracion/actualizaciones` (ya con U1, U2 y U3 fusionados)
- **Lee primero:**
  - `AGENTS.md`;
  - `docs/actualizaciones/README.md` (textos exactos en la tabla «Textos de la interfaz»);
  - `docs/rediseno/README.md` (tokens y reglas visuales);
  - `lib/services/update_service.dart` y `lib/models/update_info.dart`, que ya existen: **usa su API real, no la inventes**.
- **Objetivo:** que el usuario vea cuándo hay una versión nueva, lea las novedades y actualice con un toque; y que en Ajustes pueda buscar actualizaciones a mano y apagar la búsqueda automática.

## Contexto

- `UpdateService` (`ChangeNotifier`):
  - estado: `status`, `available`, `progress`, `errorMessage`, `autoCheck`, `installedVersionName`, `showBanner`;
  - métodos: `load`, `checkOnStartup`, `checkNow`, `downloadAndInstall`, `retryInstall`, `openInstallPermissionSettings`, `dismissBanner`, `setAutoCheck`.

  Revisa los nombres reales en el archivo.
- `lib/main.dart` crea los servicios y los entrega con `MultiProvider`. `storageService.initialize()` corre después del primer frame.
- **Ajustes** es la hoja `_showFolderOptions` de `lib/screens/home_screen.dart` (línea ~65): título «Configuración», tres accesos rápidos y tres `ListTile`.
- **Inicio** es `lib/screens/inicio_screen.dart`: un `CustomScrollView` con `InicioHeader` y luego los chips y la cuadrícula (línea ~138).
- `test/widget_test.dart` prueba la hoja «Configuración». Sus comprobaciones actuales deben seguir pasando.

## Archivos permitidos

- `lib/main.dart` (solo crear el servicio, el provider y la búsqueda al iniciar)
- `lib/screens/home_screen.dart` (solo la sección de Ajustes)
- `lib/screens/inicio_screen.dart` (solo insertar el banner)
- `lib/widgets/update_banner.dart` (**nuevo**)
- `lib/widgets/update_sheet.dart` (**nuevo**)
- `test/update_ui_test.dart` (**nuevo**)
- `test/widget_test.dart` (solo para dar el `UpdateService` falso a la app)

## Qué hacer

1. **`main.dart`:**
   - crea `UpdateService(platform: MethodChannelUpdatePlatform())` y añádelo al `MultiProvider`;
   - en el `addPostFrameCallback`, **después** de que termine `storageService.initialize()`, llama `await updateService.load()` y luego `updateService.checkOnStartup()`;
   - los errores van a `debugPrint`; nunca bloquean el arranque.
2. **`UpdateBanner`** (`update_banner.dart`): tarjeta que solo se ve si `showBanner`.
   - Estilo: fondo `AppTheme.surface`, radio 16, margen horizontal `pagePadding`.
   - Contenido: icono `system_update` en `AppTheme.accent`, el texto «Aura {versionName} disponible» (`itemTitle`), el botón «Ver novedades» (abre la hoja) y la X con tooltip «Ahora no» (`dismissBanner`).
   - En Inicio va como `SliverToBoxAdapter` justo después de `InicioHeader`.
3. **`showUpdateSheet(context)`** (`update_sheet.dart`): hoja inferior que escucha `UpdateService`.
   - **Cabecera:** «Aura {versionName}» (`titleLarge`), «{MB con 1 decimal} MB · publicada el {fecha dd/mm/aaaa}» y la lista de novedades (`notesFor('es')`) con viñetas.
   - **Según `status`:**
     - `available` o `error` → botón blanco «Actualizar» (si es `error`, el mensaje en `AppTheme.danger` y el botón dice «Reintentar»);
     - `downloading` → `LinearProgressIndicator` de acento + «Descargando… {n} %»;
     - `verifying` → «Verificando…»;
     - `installing` → «Abriendo el instalador…»;
     - `needsPermission` → el texto del permiso y el botón «Permitir» (`openInstallPermissionSettings`). Cuando la app vuelve al primer plano (`WidgetsBindingObserver`, `AppLifecycleState.resumed`), llama `retryInstall()` si sigue en `needsPermission`;
     - `readyToInstall` → botón «Instalar» (`retryInstall`).
   - Todos los colores, tamaños de letra y radios desde `AppTheme`.
4. **Ajustes** (`home_screen.dart`): después de «Escanear biblioteca ahora», un `Divider` y luego:
   - `SwitchListTile` «Buscar actualizaciones automáticamente», unido a `autoCheck` / `setAutoCheck`;
   - `ListTile` «Buscar actualizaciones», con subtítulo «Versión {installedVersionName}» e icono `system_update`. Al tocarlo:
     1. cierra la hoja;
     2. llama `checkNow()`;
     3. con `available` abre `showUpdateSheet`; con `upToDate`, `notOfficial` o `error` muestra un `SnackBar` con el texto de la especificación.
5. **Pruebas** (`test/update_ui_test.dart`), con un `UpdateService` real sobre una `UpdatePlatform` falsa, `MockClient` y directorios temporales (todo lo que escribe a disco, dentro de `tester.runAsync`):
   - el banner aparece con una versión nueva y desaparece al tocar «Ahora no»;
   - la hoja muestra las novedades, y «Actualizar» lleva a «Descargando…» y luego a «Abriendo el instalador…», con `installApk` llamado;
   - sin permiso se ve «Permitir»;
   - en Ajustes, «Buscar actualizaciones» con la misma versión muestra «Aura está al día»;
   - el interruptor cambia `autoCheck`.
6. **`widget_test.dart`:** dale a la app un `UpdateService` con plataforma falsa (no oficial) para que no llame al canal. No cambies sus comprobaciones.

## Criterios de aceptación

- [ ] `grep -n "Color(0x\|fontSize:" lib/widgets/update_banner.dart lib/widgets/update_sheet.dart` sin resultados.
- [ ] Los textos coinciden con la tabla de la especificación: `grep -n "disponible\|Ver novedades\|Ahora no\|Aura está al día\|Buscar actualizaciones automáticamente" lib/` los encuentra.
- [ ] Las pruebas del paso 5 existen y `widget_test.dart` mantiene sus comprobaciones.
- [ ] `flutter analyze --no-pub` sin problemas.

## Qué probará el humano

1. Con la 1.0.0 instalada y la 1.1.0 publicada: abrir Aura → banner → «Ver novedades» → «Actualizar» → permiso → instalador → la app se reabre en la 1.1.0 con los Me gusta intactos.
2. En Ajustes, «Buscar actualizaciones» responde «Aura está al día».
