// SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:collection';
import 'dart:ui' show FramePhase;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Rama perf/a16-jank: medición del coste de frame EN EL DISPOSITIVO del
/// dueño (Galaxy A16, Mali-G57). El HUD solo existe cuando el build se hace
/// con `--dart-define=PERF_HUD=true` (los flavors perf/perfSkia de CI); en
/// cualquier otro build este widget es transparente y no se registra nada.
///
/// [kPerfRendererLabel] distingue visualmente el experimento A/B: el flavor
/// `perf` (Impeller, el renderer por defecto) contra `perfSkia`
/// (`EnableImpeller=false`, Skia GLES). Motivación: en GPUs de gama baja
/// Impeller rinde peor que Skia (flutter/flutter#192364, Adreno 702, 3.5x
/// peor raster en 3.47) y su atlas de glifos se reconstruye entero con
/// alfabetos nuevos (flutter/flutter#190027, árabe con diacríticos), justo
/// lo que esta rama añadió con la traducción completa.
const bool kPerfHudEnabled = bool.fromEnvironment('PERF_HUD');
const String kPerfRendererLabel = String.fromEnvironment(
  'PERF_RENDERER_LABEL',
  defaultValue: '?',
);

/// Envuelve la app con una placa opaca (sin transparencias, regla de la
/// rama) que muestra fps, p95 de UI y raster y el porcentaje de frames que
/// superan 16.7 ms, actualizada dos veces por segundo.
class PerfHudHost extends StatefulWidget {
  const PerfHudHost({required this.child, super.key});

  final Widget child;

  @override
  State<PerfHudHost> createState() => _PerfHudHostState();
}

class _FrameSample {
  const _FrameSample({
    required this.buildUs,
    required this.rasterUs,
    required this.totalUs,
    required this.endUs,
  });

  final int buildUs;
  final int rasterUs;
  final int totalUs;
  final int endUs;
}

class _PerfHudHostState extends State<PerfHudHost> {
  /// Ventana rodante de frames recientes (unos 6 s a 90 fps como máximo).
  final Queue<_FrameSample> _samples = Queue<_FrameSample>();
  Timer? _ticker;
  String _text = '';

  @override
  void initState() {
    super.initState();
    if (!kPerfHudEnabled) return;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _ticker = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _refresh(),
    );
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _samples.addLast(
        _FrameSample(
          buildUs: t.buildDuration.inMicroseconds,
          rasterUs: t.rasterDuration.inMicroseconds,
          totalUs: t.totalSpan.inMicroseconds,
          endUs: t.timestampInMicroseconds(FramePhase.rasterFinish),
        ),
      );
    }
    while (_samples.length > 540) {
      _samples.removeFirst();
    }
  }

  double _percentile(List<int> values, double q) {
    final sorted = List<int>.of(values)..sort();
    return sorted[(q * (sorted.length - 1)).round()] / 1000.0;
  }

  void _refresh() {
    if (!mounted || _samples.isEmpty) return;
    final cutoff = _samples.last.endUs - 2000000;
    while (_samples.isNotEmpty && _samples.first.endUs < cutoff - 4000000) {
      _samples.removeFirst();
    }
    final recent = [for (final s in _samples) if (s.endUs >= cutoff) s];
    if (recent.length < 5) return;
    final spanUs = recent.last.endUs - recent.first.endUs;
    if (spanUs <= 0) return;
    final fps = (recent.length - 1) * 1e6 / spanUs;
    final janky = recent.where((s) => s.totalUs > 16700).length;
    final line =
        '$kPerfRendererLabel · ${fps.toStringAsFixed(0)} fps · '
        'UI p95 ${_percentile([for (final s in recent) s.buildUs], .95).toStringAsFixed(1)}ms · '
        'GPU p95 ${_percentile([for (final s in recent) s.rasterUs], .95).toStringAsFixed(1)}ms · '
        '>16.7ms ${(100 * janky / recent.length).toStringAsFixed(0)}%';
    if (line != _text) setState(() => _text = line);
  }

  @override
  void dispose() {
    _ticker?.cancel();
    if (kPerfHudEnabled) {
      SchedulerBinding.instance.removeTimingsCallback(_onTimings);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!kPerfHudEnabled) return widget.child;
    return Stack(
      textDirection: TextDirection.ltr,
      children: [
        widget.child,
        Positioned(
          left: 8,
          top: MediaQuery.paddingOf(context).top + 4,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              color: const Color(0xFF000000),
              child: Text(
                _text.isEmpty ? '$kPerfRendererLabel · …' : _text,
                textDirection: TextDirection.ltr,
                style: const TextStyle(
                  color: Color(0xFF7CFF6B),
                  fontSize: 10,
                  fontFamily: 'monospace',
                  height: 1.2,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
