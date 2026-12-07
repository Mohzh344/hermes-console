# SPDX-License-Identifier: GPL-3.0-only

# Perf report - rama perf/a16-jank (fork Mohzh344/hermes-console)

Objetivo (petición del dueño, 6 dic 2026):

1. Encontrar la causa del jank en el Galaxy A16 4G (Helio G99, Mali-G57,
   ~3.7 GB RAM, panel 90 Hz, Android 15) y verificar el arreglo en toda la
   app.
2. Eliminar el efecto transparente por completo: todo opaco, acorde al tema
   seleccionado en la app.

## Causa raíz (con evidencia en el código)

### 1. El blur del "Liquid Material" se ACTIVA en el A16

`FrostedBackdropPolicy` (lib/core/widgets/frosted_backdrop.dart) enciende el
blur sólo si el dispositivo se clasifica "high-end"
(`blurNeedsHighEnd = true`): clase de rendimiento multimedia de Android >= 31
o >= 7.5 GB de RAM. El A16 corre Android 15, que reporta
`mediaPerformanceClass >= 31`, así que la política clasifica el teléfono como
high-end y ENCIENDE el blur, a pesar de la Mali-G57.

En esa GPU, `BackdropFilter` bajo Impeller es el camino lento conocido
(flutter/flutter#174984), el mismo mecanismo ya confirmado en la app Pomelu
sobre este mismo dispositivo. El chrome de la app (cabecera, dock, píldoras,
overlays, hojas) renderiza con blur en todas las pantallas, así que el jank
es de toda la app y no de una vista.

### 2. La app renderiza a 60 Hz en un panel de 90 Hz

`MainActivity.kt` no fija `preferredDisplayModeId`, así que Flutter arranca a
60 Hz aunque el panel llegue a 90 (flutter/flutter#35162). Todo se ve
entrecortado aunque cada frame llegue a tiempo. Mismo arreglo que el
hi-refresh confirmado en Pomelu.

### Descartadas con evidencia

- **Rebuilds por streaming del chat**: ya coalescidos upstream (el servicio
  coalesca deltas a 30 Hz; los notifiers limitan cada delta al subtree; el
  progreso de herramientas se coalesca por frame). No tocar.
- **RoundedSuperellipse**: se usa sólo como borde pintado
  (soft_tokens.dart), no como clip con blur (el camino caro de
  flutter/flutter#167366). No tocar.
- **Listas**: el sistema de diseño prohíbe filtros en item builders
  (docs/LIQUID_MATERIAL.md) y el código lo respeta.

## Cambios

1. **Chrome opaco permanente** (`lib/core/widgets/frosted_backdrop.dart`):
   nuevo `FrostedBackdropPolicy.opaqueChrome = true`; `blursIn()` devuelve
   false siempre. Cada `FrostedBackdrop`/`HermesGlassStrip` toma su fallback
   de diseño propio: `Color.alphaBlend(veil, theme.background)` = relleno
   OPACO del color del tema seleccionado, sin `BackdropFilter` en ninguna
   superficie, sin shader GPU. El código del glass queda intacto; los tests
   que lo ejercitan lo reactivan con `opaqueChrome = false`.
2. **90 Hz** (`MainActivity.kt`): `preferHighestRefreshRate()` pide el modo
   más rápido del panel en `onCreate`.
3. **Flavor `perf`** (`android/app/build.gradle.kts`):
   `applicationIdSuffix = ".perf"`, `versionNameSuffix = "-perf"`, instalable
   junto a la app de Play sin perder datos.
4. **CI del fork** (`.github/workflows/perf-build.yml`): analyze
   (`--fatal-infos`) + suite de tests en shards (como pr-quality.yml) + APK
   release arm64 del flavor perf, firmado con keystore de CI en secrets
   (nunca commiteado).

## Tests

Los tests que activan el blur explícitamente (`blurAllowed.value = true`)
ahora también ponen `opaqueChrome = false`, así que el glass sigue probado y
la app de producción es opaca.

## Verificación en el dispositivo (pendiente del dueño)

- Instalar el APK `app-perf-release.apk` (dev.xpetalab.hermesconsole.perf).
- Esperado: cero transparencia/blur en toda la app, colores sólidos del tema
  elegido, scroll y animaciones a 90 Hz.

## Ronda 2 (perf-test-2): experimento A/B de renderer + HUD de frame times

Tras perf-test-1 el dueño reporta que aún nota caídas de frames. El blur ya
no es la fuente; el sospechoso siguiente es el renderer. Evidencia:

- flutter/flutter#192364 (abierto, 3.47.2): en una GPU de gama baja
  (Adreno 702) Impeller rinde 3.5x peor en raster que Skia; medido en el
  mismo dispositivo con y sin el opt-out del manifest.
- flutter/flutter#190027 (abierto): el atlas de glifos de Impeller se
  reconstruye entero (45-57 ms de raster bloqueado) ante texto denso con
  diacríticos y familias nuevas; exactamente lo que añade la traducción
  árabe completa de esta rama. Con Skia el coste desaparece.
- El A16 (Mali-G57, Helio G99) es una GPU de la misma clase.

Cambios:

1. **Flavor `perfSkia`**: idéntico a `perf` pero con
   `io.flutter.embedding.android.EnableImpeller=false` en el manifest del
   flavor (el opt-out sigue vigente en 3.47, verificado en engine 3.47.0 y
   medido en 3.47.6). `applicationIdSuffix = ".perfskia"`: se instala junto
   a los otros dos. Etiquetas del launcher: "Console IMPELLER" vs
   "Console SKIA".
2. **HUD de medición** (`lib/core/widgets/perf_hud.dart`): solo activo con
   `--dart-define=PERF_HUD=true` (lo ponen los builds perf de CI). Placa
   opaca con fps, p95 de UI y de raster y % de frames >16.7 ms, dos veces
   por segundo, con la etiqueta del renderer (IMPELLER/SKIA).
3. CI: el job de APK construye ambos flavors y sube ambos APKs.

Verificación pedida al dueño: instalar ambos APKs, abrir el mismo chat en
cada uno, hacer scroll y comparar las placas (fps / p95 / %>16.7ms) y la
sensación. Eso decide el renderer del build final con datos de SU teléfono.
