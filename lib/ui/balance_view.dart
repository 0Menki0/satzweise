import 'package:material_ui/material_ui.dart';

import '../logic/balance.dart';
import '../logic/controller.dart';
import '../logic/muscles.dart';
import 'muscle_map.dart';
import 'theme.dart';

const balanceColors = {
  BalanceLevel.low: Color(0xFF2F6FD0),
  BalanceLevel.someLow: Color(0xFFA9C7F0),
  BalanceLevel.good: Color(0xFF3FA66B),
  BalanceLevel.high: Color(0xFFE58A1F),
};

String _n(double v) => v >= 10 || v == v.roundToDouble() ? v.round().toString() : v.toStringAsFixed(1).replaceAll('.', ',');

String _list(List<Muscle> ms) => ms.map((m) => m.label).join(', ');

/// Einschätzung der letzten 4 Wochen: welcher Muskel kommt zu kurz, welcher
/// bekommt viel.
class BalanceView extends StatelessWidget {
  const BalanceView({super.key, required this.c});
  final AppController c;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    final b = balance(c.sessions, c.now, (n) => c.tryExercise(n)?.group);
    final mute = TextStyle(fontSize: 12, color: col.mute);
    if (b.sessionCount == 0) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 40),
        child: Text('In den letzten 4 Wochen gibt es kein Training. Sobald du wieder trainierst, siehst du hier, welche Muskeln zu kurz kommen.',
            textAlign: TextAlign.center, style: mute),
      );
    }
    final low = [...b.where(BalanceLevel.low), ...b.where(BalanceLevel.someLow)];
    final high = b.where(BalanceLevel.high).reversed.toList();
    final imb = b.imbalances();
    final planId = c.sessions.isEmpty ? null : (c.sessions.toList()..sort((x, y) => y.start.compareTo(x.start))).first.plan;
    final sugg = [
      for (final m in b.where(BalanceLevel.low).take(3))
        if (suggestionFor(m, c.exercises, planId) case final s?) (m, s)
    ];
    final order = [...Muscle.values]..sort((x, y) => b.perWeek[y]!.compareTo(b.perWeek[x]!));

    Widget card(String title, Widget child, {String? trailing}) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: col.surface, borderRadius: BorderRadius.circular(14), border: Border.all(color: col.line)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14))),
              if (trailing != null) Text(trailing, style: mute.copyWith(fontSize: 11)),
            ]),
            const SizedBox(height: 8),
            child,
          ]),
        );

    final weeks = b.weeks >= 3.95 ? '4 Wochen' : '${_n(b.weeks)} Wochen';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      card(
        'Muskelbalance',
        trailing: '$weeks · ${b.sessionCount} Einheiten',
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          MuscleMap(load: {for (final m in Muscle.values) m: 1}, colorOf: (m) => balanceColors[b.level(m)]!),
          const SizedBox(height: 8),
          Wrap(alignment: WrapAlignment.center, spacing: 12, runSpacing: 4, children: [
            for (final l in BalanceLevel.values)
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 10, height: 10, decoration: BoxDecoration(color: balanceColors[l], borderRadius: BorderRadius.circular(3))),
                const SizedBox(width: 4),
                Text(l.label, style: mute.copyWith(fontSize: 11)),
              ]),
          ]),
          const SizedBox(height: 10),
          if (low.isEmpty && high.isEmpty)
            const Text('Alle Muskeln bekommen genug Sätze. Gut verteilt!', style: TextStyle(fontSize: 13))
          else ...[
            for (final (t, ms) in [('Zu wenig', b.where(BalanceLevel.low)), ('Etwas wenig', b.where(BalanceLevel.someLow))])
              if (ms.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text.rich(TextSpan(children: [
                    TextSpan(text: '$t: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                    TextSpan(text: _list(ms)),
                  ]), style: const TextStyle(fontSize: 13)),
                ),
            if (high.isNotEmpty)
              Text.rich(TextSpan(children: [
                const TextSpan(text: 'Viel: ', style: TextStyle(fontWeight: FontWeight.w600)),
                TextSpan(text: _list(high)),
              ]), style: const TextStyle(fontSize: 13)),
          ],
        ]),
      ),
      if (imb.isNotEmpty)
        card(
          'Gegenspieler',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final i in imb)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${i.strong} ${_n(i.a)} : ${i.weak} ${_n(i.b)} Sätze pro Woche. ${i.strong} überwiegt deutlich.',
                    style: const TextStyle(fontSize: 13)),
              ),
          ]),
        ),
      if (sugg.isNotEmpty)
        card(
          'Vorschlag',
          Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (final (m, s) in sugg)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text('${m.label}: ${s.exercise.name}${s.day == null ? '' : ' am ${s.day!.name}-Tag'}',
                    style: const TextStyle(fontSize: 13)),
              ),
          ]),
        ),
      card(
        'Sätze pro Woche',
        trailing: 'grün = 10–20',
        Column(children: [for (final m in order) _Bar(m: m, v: b.perWeek[m]!, level: b.level(m))]),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
        child: Text(
            'Das ist eine Einschätzung aus deinen Sätzen der letzten 4 Wochen. Der Hauptmuskel einer Übung zählt voll, mithelfende Muskeln halb. '
            'Übungen mit Rückmeldung „Leicht“ zählen halb. Richtwert für große Muskeln: 10 bis 20 Sätze pro Woche. '
            'Kleine Muskeln wie Unterarme oder Nacken arbeiten bei vielen Übungen mit und brauchen weniger.',
            style: mute.copyWith(fontSize: 11)),
      ),
    ]);
  }
}

class _Bar extends StatelessWidget {
  const _Bar({required this.m, required this.v, required this.level});
  final Muscle m;
  final double v;
  final BalanceLevel level;

  static const _max = 26.0;

  @override
  Widget build(BuildContext context) {
    final col = AppColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(children: [
        SizedBox(width: 118, child: Text(m.label, style: const TextStyle(fontSize: 12), overflow: TextOverflow.ellipsis)),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final w = box.maxWidth;
            return SizedBox(
              height: 12,
              child: Stack(children: [
                Positioned.fill(child: DecoratedBox(decoration: BoxDecoration(color: col.soft, borderRadius: BorderRadius.circular(4)))),
                if (!minorMuscles.contains(m))
                  Positioned(
                      left: w * 10 / _max,
                      width: w * 10 / _max,
                      top: 0,
                      bottom: 0,
                      child: ColoredBox(color: balanceColors[BalanceLevel.good]!.withValues(alpha: 0.15))),
                Positioned(
                    left: 0,
                    top: 2,
                    bottom: 2,
                    width: w * (v.clamp(0, _max) / _max),
                    child: DecoratedBox(
                        decoration: BoxDecoration(color: balanceColors[level], borderRadius: BorderRadius.circular(3)))),
              ]),
            );
          }),
        ),
        SizedBox(width: 34, child: Text(_n(v), textAlign: TextAlign.right, style: TextStyle(fontSize: 12, color: col.mute))),
      ]),
    );
  }
}
