import 'dart:async';
import 'dart:convert';

import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';

import '../data/catalog.dart';
import '../data/models.dart';
import '../logic/coach.dart';
import '../logic/controller.dart';
import '../logic/muscles.dart';
import '../logic/timeline.dart';
import '../logic/workout.dart' show clock;
import 'muscle_map.dart';
import 'pictogram.dart';
import 'theme.dart';
import 'widgets.dart';

const _hrColor = Color(0xFFC2185B);
const _setBand = Color(0x33E2322B);
const _warmBand = Color(0x33A89F92);

/// Eine gespeicherte Einheit auf eigener Seite: Kennzahlen, Puls, Muskeln
/// und der ganze Ablauf mit Aufwärmen, Sätzen und Pausen.
class SessionPage extends StatelessWidget {
  const SessionPage({super.key, required this.c, required this.id});
  final AppController c;
  final String id;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final s = c.sessions.where((x) => x.id == id).firstOrNull;
        if (s == null) return Scaffold(appBar: AppBar(), body: const SizedBox());
        return Scaffold(
          appBar: AppBar(title: const Text('Verlauf')),
          body: _Body(c: c, s: s),
        );
      },
    );
  }
}

class _Body extends StatelessWidget {
  const _Body({required this.c, required this.s});
  final AppController c;
  final Session s;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final hr = heartRate(s);
    final st = hrStats(hr);
    final steps = timeline(s);
    final end = s.start.add(Duration(seconds: s.durationSec));
    final hm = DateFormat('HH:mm');
    return ListView(padding: const EdgeInsets.fromLTRB(18, 0, 18, 32), children: [
      Text(DateFormat('EEEE, d. MMMM', 'de_DE').format(s.start), style: display(context, 24)),
      const SizedBox(height: 6),
      Row(children: [
        DayTag(s.day, suffix: ' · ${s.place.label}'),
        const SizedBox(width: 8),
        Text('${hm.format(s.start)}–${hm.format(end)}', style: TextStyle(fontSize: 13, color: col.mute)),
      ]),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: Kpi('${(s.durationSec / 60).round()} min', 'Dauer')),
        const SizedBox(width: 6),
        Expanded(child: Kpi('${s.setCount}', 'Sätze')),
        const SizedBox(width: 6),
        Expanded(child: st == null ? Kpi(kg(s.volume), 'bewegt') : Kpi('${st.avg}', 'Ø Puls')),
        if (st != null) ...[const SizedBox(width: 6), Expanded(child: Kpi('${st.max}', 'max Puls'))],
      ]),
      const SizedBox(height: 12),
      _Card(
        title: 'Puls',
        trailing: hr.isEmpty ? null : 'Minuten',
        child: hr.isEmpty
            ? Text('Kein Puls: Dieses Training lief ohne Uhr oder mit einer älteren Version.',
                style: TextStyle(fontSize: 13, color: col.mute))
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _HrScrub(hr: hr, steps: steps, total: s.durationSec),
                const SizedBox(height: 6),
                Wrap(spacing: 14, children: [
                  _legend(_setBand, 'Satz', col),
                  _legend(_warmBand, 'Aufwärmen', col),
                  _legend(_hrColor, 'Puls', col, line: true),
                ]),
              ]),
      ),
      const SizedBox(height: 12),
      _Card(
        title: 'Muskeln',
        child: Column(children: [
          MuscleMap(load: muscleLoad(s.items, (n) => c.tryExercise(n)?.group), figureWidth: 96),
          const SizedBox(height: 6),
          const MuscleLegend(),
        ]),
      ),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: Text('Ablauf', style: display(context, 20))),
        Text(hr.isEmpty ? 'Dauer' : 'Dauer · Puls', style: TextStyle(fontSize: 12, color: col.mute)),
      ]),
      const SizedBox(height: 4),
      for (final (ii, it) in s.items.indexed) ...[
        Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 4),
          child: Row(children: [
            Pictogram(kind: pictogramFor(c.tryExercise(it.exercise), it.exercise), size: 32),
            const SizedBox(width: 10),
            Expanded(
              child: Wrap(spacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(it.exercise, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                MachineBadge(it.machine),
              ]),
            ),
            if (it.rating != null) Text(it.rating!.label, style: TextStyle(fontSize: 12, color: col.mute)),
          ]),
        ),
        for (final step in steps.where((x) => x.item == ii))
          _StepRow(c: c, s: s, step: step, hr: hr),
      ],
      const SizedBox(height: 8),
      Text('Tipp: Einen Satz antippen, um ihn zu löschen.', style: TextStyle(fontSize: 12, color: col.mute)),
      const SizedBox(height: 8),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => _confirmDelete(context, c, s),
          icon: const Icon(Icons.delete_outline, size: 18),
          label: const Text('Training löschen'),
          style: TextButton.styleFrom(foregroundColor: AppColors.red),
        ),
      ),
    ]);
  }

  Widget _legend(Color c, String t, AppColors col, {bool line = false}) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 12, height: line ? 2.5 : 9,
            decoration: BoxDecoration(color: line ? c : c.withValues(alpha: .45), borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(t, style: TextStyle(fontSize: 11, color: col.mute)),
      ]);
}

class _Card extends StatelessWidget {
  const _Card({required this.title, required this.child, this.trailing});
  final String title;
  final String? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: col.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: col.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
          if (trailing != null) Text(trailing!, style: TextStyle(fontSize: 11, color: col.mute)),
        ]),
        const SizedBox(height: 8),
        child,
      ]),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.c, required this.s, required this.step, required this.hr});
  final AppController c;
  final Session s;
  final TimelineStep step;
  final List<(int, int)> hr;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final st = step.start == null ? null : hrStats(hr, step.start, step.end);
    final (dot, label) = switch (step.kind) {
      StepKind.warmup => (const Color(0xFFB8AFA3), 'Aufwärmen'),
      StepKind.rest => (col.blue, 'Pause'),
      StepKind.set => (AppColors.red, ''),
    };
    final e = c.tryExercise(step.exercise);
    final row = Container(
      padding: const EdgeInsets.symmetric(vertical: 7),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: col.line))),
      child: Row(children: [
        Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
          child: step.kind == StepKind.set
              ? Text.rich(TextSpan(children: [
                  TextSpan(text: 'Satz ${step.setNo}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' · ${setLabel(e, step.set!.reps, step.set!.weight)}'),
                ]), style: const TextStyle(fontSize: 14))
              : Text(label, style: TextStyle(fontSize: 14, color: col.mute)),
        ),
        SizedBox(
          width: 48,
          child: Text(step.duration == null ? '–' : clock(step.duration!),
              textAlign: TextAlign.right, style: TextStyle(fontSize: 13, color: col.mute, fontFeatures: const [FontFeature.tabularFigures()])),
        ),
        if (hr.isNotEmpty)
          SizedBox(
            width: 62,
            child: Text(st == null ? '' : (step.kind == StepKind.set ? 'max ${st.max}' : 'Ø ${st.avg}'),
                textAlign: TextAlign.right, style: const TextStyle(fontSize: 12, color: _hrColor)),
          ),
      ]),
    );
    if (step.kind != StepKind.set) return row;
    return InkWell(onTap: () => _confirmDeleteSet(context, c, s, step), child: row);
  }
}

/// Pulskurve mit Sätzen (rot) und Aufwärmen (beige) als Streifen.
/// Pulskurve, über die man mit dem Finger fährt: Puls, Zeit und was gerade
/// lief (Übung und Satz, Aufwärmen oder Pause).
class _HrScrub extends StatefulWidget {
  const _HrScrub({required this.hr, required this.steps, required this.total});
  final List<(int, int)> hr;
  final List<TimelineStep> steps;
  final int total;

  @override
  State<_HrScrub> createState() => _HrScrubState();
}

class _HrScrubState extends State<_HrScrub> {
  int? cursor;
  Timer? _hide;

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _at(double dx, double width) {
    _hide?.cancel();
    final t1 = _HrChart.span(widget.hr, widget.total);
    final w = width - _HrChart.left - _HrChart.right;
    setState(() => cursor = ((dx - _HrChart.left) / w * t1).clamp(0, t1).round());
  }

  // Nach dem Loslassen bleibt die Anzeige kurz stehen.
  void _release() {
    _hide?.cancel();
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => cursor = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) => _at(d.localPosition.dx, width),
        onHorizontalDragUpdate: (d) => _at(d.localPosition.dx, width),
        onHorizontalDragEnd: (_) => _release(),
        onHorizontalDragCancel: _release,
        onTapDown: (d) => _at(d.localPosition.dx, width),
        onTapUp: (_) => _release(),
        child: SizedBox(
          height: 180,
          child: CustomPaint(
            size: Size.infinite,
            painter: _HrChart(widget.hr, widget.steps, widget.total, col.line, col.mute,
                cursor: cursor, ink: col.ink, surface: col.surface),
          ),
        ),
      );
    });
  }
}

class _HrChart extends CustomPainter {
  _HrChart(this.hr, this.steps, this.total, this.grid, this.mute, {this.cursor, this.ink = Colors.black, this.surface = Colors.white});
  final List<(int, int)> hr;
  final List<TimelineStep> steps;
  final int total;
  final Color grid, mute, ink, surface;

  /// Sekunde unter dem Finger; null = keine Anzeige.
  final int? cursor;

  static const left = 4.0, right = 26.0, top = 36.0, bottom = 16.0;

  /// Dargestellte Dauer in Sekunden.
  static double span(List<(int, int)> hr, int total) =>
      [total, if (hr.isNotEmpty) hr.last.$1].reduce((a, b) => a > b ? a : b).toDouble();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width - left - right, h = size.height - top - bottom;
    final t1 = span(hr, total);
    var lo = hr.map((e) => e.$2).reduce((a, b) => a < b ? a : b), hi = hr.map((e) => e.$2).reduce((a, b) => a > b ? a : b);
    lo = ((lo - 10) ~/ 20) * 20;
    hi = ((hi + 29) ~/ 20) * 20;
    double x(num t) => left + t / t1 * w;
    double y(num v) => top + h - (v - lo) / (hi - lo) * h;
    for (final st in steps) {
      if (st.start == null || st.end == null || st.kind == StepKind.rest) continue;
      final r = Rect.fromLTRB(x(st.start!), top, x(st.end!).clamp(x(st.start!) + 1.2, size.width), top + h);
      canvas.drawRect(r, Paint()..color = st.kind == StepKind.set ? _setBand : _warmBand);
    }
    final gp = Paint()
      ..color = grid
      ..strokeWidth = 1;
    final ts = TextStyle(fontSize: 9, color: mute);
    for (var v = lo; v <= hi; v += 20) {
      canvas.drawLine(Offset(left, y(v)), Offset(left + w, y(v)), gp);
      final tp = TextPainter(text: TextSpan(text: '$v', style: ts), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset(left + w + 4, y(v) - tp.height / 2));
    }
    final stepMin = t1 / 60 > 60 ? 20 : 10;
    for (var m = 0; m * 60 <= t1; m += stepMin) {
      final tp = TextPainter(text: TextSpan(text: '$m', style: ts), textDirection: TextDirection.ltr)..layout();
      tp.paint(canvas, Offset((x(m * 60) - tp.width / 2).clamp(0, size.width - tp.width), top + h + 3));
    }
    final path = Path();
    var first = true;
    int? prevT;
    for (final (t, v) in hr) {
      // Lücke (keine Werte vom Handy erhalten): Linie unterbrechen.
      if (first || (prevT != null && t - prevT > 40)) {
        path.moveTo(x(t), y(v));
      } else {
        path.lineTo(x(t), y(v));
      }
      first = false;
      prevT = t;
    }
    canvas.drawPath(
        path,
        Paint()
          ..color = _hrColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..strokeJoin = StrokeJoin.round);
    final c = cursor;
    if (c == null) {
      final hint = TextPainter(
          text: TextSpan(text: 'Mit dem Finger über die Kurve fahren', style: TextStyle(fontSize: 11, color: mute)),
          textDirection: TextDirection.ltr)
        ..layout(maxWidth: size.width);
      hint.paint(canvas, Offset(left, (top - hint.height) / 2));
      return;
    }
    // Senkrechte Linie, Punkt auf der Kurve und oben ein Kästchen.
    final cx = x(c);
    canvas.drawLine(Offset(cx, top), Offset(cx, top + h), Paint()
      ..color = ink.withValues(alpha: .6)
      ..strokeWidth = 1);
    final bpm = hrAt(hr, c);
    if (bpm != null) {
      canvas.drawCircle(Offset(cx, y(bpm)), 5, Paint()..color = surface);
      canvas.drawCircle(Offset(cx, y(bpm)), 3.5, Paint()..color = _hrColor);
    }
    final what = stepLabelAt(steps, c);
    final tp = TextPainter(
      text: TextSpan(children: [
        TextSpan(text: bpm == null ? '– ' : '$bpm ', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _hrColor)),
        TextSpan(text: 'bpm · ${clock(c)}\n', style: TextStyle(fontSize: 10, color: mute)),
        TextSpan(text: what, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: ink)),
      ]),
      textDirection: TextDirection.ltr,
      maxLines: 2,
      ellipsis: '…',
    )..layout(maxWidth: size.width - 12);
    final bw = tp.width + 12, bh = tp.height + 6;
    final bx = (cx - bw / 2).clamp(0.0, size.width - bw);
    final r = RRect.fromRectAndRadius(Rect.fromLTWH(bx, 0, bw, bh), const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = surface);
    canvas.drawRRect(r, Paint()
      ..color = grid
      ..style = PaintingStyle.stroke);
    tp.paint(canvas, Offset(bx + 6, 3));
  }

  @override
  bool shouldRepaint(_HrChart old) => old.hr != hr || old.total != total || old.cursor != cursor || old.ink != ink;
}

Future<void> _confirmDelete(BuildContext context, AppController c, Session s) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Training löschen?'),
      content: Text('${dayById(s.day).name} am ${dayLabel(s.start)} mit ${s.items.length} Übungen und ${s.setCount} Sätzen '
          'wird gelöscht. Die Gewichtsvorgaben richten sich danach wieder nach deinem letzten verbliebenen Training.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Löschen'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final gone = c.deleteSession(s.id);
  Navigator.of(context).pop();
  if (gone == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: const Text('Training gelöscht'),
      duration: const Duration(seconds: 8),
      action: SnackBarAction(label: 'Rückgängig', onPressed: () => c.restoreSession(gone.session, gone.nextWeights)),
    ));
}

Future<void> _confirmDeleteSet(BuildContext context, AppController c, Session s, TimelineStep step) async {
  final e = c.tryExercise(step.exercise);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Satz löschen?'),
      content: Text('${step.exercise}, Satz ${step.setNo}: ${setLabel(e, step.set!.reps, step.set!.weight)}'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Löschen'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  final backup = jsonEncode(s.toJson());
  final lastOne = s.setCount == 1;
  c.deleteSetFromSession(s.id, step.item!, step.setIndex!);
  if (lastOne && context.mounted) Navigator.of(context).pop();
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: const Text('Satz gelöscht'),
      duration: const Duration(seconds: 8),
      action: SnackBarAction(
          label: 'Rückgängig', onPressed: () => c.replaceSession(Session.fromJson(jsonDecode(backup) as Map<String, dynamic>))),
    ));
}
