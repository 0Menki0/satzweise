import '../data/models.dart';

enum StepKind { warmup, set, rest }

/// Ein Schritt im Ablauf einer Einheit, Zeiten in Sekunden seit Beginn.
class TimelineStep {
  TimelineStep(this.kind, this.exercise, this.start, this.end, {this.setNo, this.set, this.item, this.setIndex});
  final StepKind kind;
  final String exercise;
  final int? start, end;
  final int? setNo;
  final SetEntry? set;
  final int? item, setIndex;

  int? get duration => start == null || end == null ? null : end! - start!;
}

/// Ablauf einer gespeicherten Einheit: je Übung Aufwärmen, Sätze und die
/// Pausen dazwischen. Ältere Einheiten ohne Zeiten haben nur Sätze.
List<TimelineStep> timeline(Session s) {
  int? off(DateTime? t) => t?.difference(s.start).inSeconds;
  final out = <TimelineStep>[];
  for (final (ii, it) in s.items.indexed) {
    int? prevEnd;
    for (final (si, x) in it.sets.indexed) {
      final end = off(x.finishedAt);
      final start = end == null ? null : end - x.durationSec;
      if (si == 0 && it.warmupStart != null && start != null) {
        out.add(TimelineStep(StepKind.warmup, it.exercise, off(it.warmupStart), start, item: ii));
      }
      if (prevEnd != null && start != null && start > prevEnd) {
        out.add(TimelineStep(StepKind.rest, it.exercise, prevEnd, start, item: ii));
      }
      out.add(TimelineStep(StepKind.set, it.exercise, start, end, setNo: si + 1, set: x, item: ii, setIndex: si));
      prevEnd = end;
    }
  }
  return out;
}

/// Puls einer Einheit als (Sekunde, Schläge/min).
List<(int, int)> heartRate(Session s) => [for (var i = 0; i + 1 < s.hr.length; i += 2) (s.hr[i], s.hr[i + 1])];

/// Durchschnitt und Höchstwert im Zeitraum; null ohne Messwerte.
({int avg, int max})? hrStats(List<(int, int)> hr, [int? from, int? to]) {
  final v = [
    for (final (t, b) in hr)
      if ((from == null || t >= from) && (to == null || t <= to)) b
  ];
  if (v.isEmpty) return null;
  return (avg: (v.reduce((a, b) => a + b) / v.length).round(), max: v.reduce((a, b) => a > b ? a : b));
}

/// Pulswert zur Sekunde [t]: der nächste Messwert, höchstens 20 s entfernt.
int? hrAt(List<(int, int)> hr, int t) {
  (int, int)? best;
  for (final p in hr) {
    if (best == null || (p.$1 - t).abs() < (best.$1 - t).abs()) best = p;
  }
  return best == null || (best.$1 - t).abs() > 20 ? null : best.$2;
}

/// Was zur Sekunde [t] lief: „Bankdrücken, Satz 2“, „Bankdrücken,
/// Aufwärmen“ oder „Pause“ (auch zwischen zwei Übungen).
String stepLabelAt(List<TimelineStep> steps, int t) {
  final timed = steps.where((s) => s.start != null && s.end != null).toList();
  for (final s in timed) {
    if (t >= s.start! && t <= s.end!) {
      return switch (s.kind) {
        StepKind.set => '${s.exercise}, Satz ${s.setNo}',
        StepKind.warmup => '${s.exercise}, Aufwärmen',
        StepKind.rest => 'Pause',
      };
    }
  }
  if (timed.isEmpty || t < timed.first.start!) return 'Start';
  if (t > timed.last.end!) return 'Ende';
  return 'Pause';
}
