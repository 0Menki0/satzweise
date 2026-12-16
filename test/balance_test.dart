import 'package:flutter_test/flutter_test.dart';
import 'package:satzweise/data/models.dart';
import 'package:satzweise/logic/balance.dart';
import 'package:satzweise/logic/muscles.dart';
import 'package:satzweise/logic/timeline.dart';

final _t0 = DateTime(2026, 11, 2, 18);

ExerciseLog _log(String n, int sets, {Rating? rating}) => ExerciseLog(
    exercise: n, rating: rating, sets: [for (var i = 0; i < sets; i++) SetEntry(reps: 8, weight: 50, done: true)]);

Session _s(DateTime start, List<ExerciseLog> items) =>
    Session(id: '${start.millisecondsSinceEpoch}', start: start, durationSec: 3600, plan: 'gk', day: 'gk', items: items);

void main() {
  test('Ablauf: Aufwärmen, Sätze und Pausen mit Zeiten', () {
    final s = _s(_t0, [
      ExerciseLog(exercise: 'Latzug', warmupStart: _t0, sets: [
        SetEntry(reps: 8, weight: 50, done: true, durationSec: 30, finishedAt: _t0.add(const Duration(seconds: 150))),
        SetEntry(reps: 8, weight: 50, done: true, durationSec: 30, finishedAt: _t0.add(const Duration(seconds: 300))),
      ]),
    ]);
    final tl = timeline(s);
    expect(tl.map((e) => e.kind), [StepKind.warmup, StepKind.set, StepKind.rest, StepKind.set]);
    expect([tl[0].start, tl[0].end], [0, 120]);
    expect(tl[2].duration, 120);
    expect(tl[3].setNo, 2);
  });

  test('Pulswerte: Durchschnitt und Höchstwert im Zeitraum', () {
    final s = _s(_t0, [])..hr.addAll([0, 100, 10, 120, 20, 140, 30, 90]);
    final hr = heartRate(s);
    expect(hr.length, 4);
    expect(hrStats(hr), (avg: 113, max: 140));
    expect(hrStats(hr, 10, 20), (avg: 130, max: 140));
    expect(hrStats([]), null);
  });

  test('Balance: Sätze pro Woche, Leicht zählt halb, kleine Muskeln nie zu wenig', () {
    final now = _t0.add(const Duration(days: 40));
    final sessions = [
      // älter als 4 Wochen: zählt nicht
      _s(_t0, [_log('Wadenheben', 50)]),
      for (var w = 0; w < 4; w++)
        _s(now.subtract(Duration(days: 3 + 7 * w)), [
          _log('Bankdrücken', 12),
          _log('Latzug', 4),
          _log('Beinstrecker', 8, rating: Rating.leicht),
        ]),
    ];
    final b = balance(sessions, now, (_) => null);
    expect(b.sessionCount, 4);
    expect(b.weeks, 4);
    expect(b.perWeek[Muscle.calves], 0);
    expect(b.perWeek[Muscle.quads], 4, reason: 'Leicht zählt halb');
    expect(b.level(Muscle.chest), BalanceLevel.good);
    expect(b.level(Muscle.calves), BalanceLevel.low);
    expect(b.level(Muscle.forearms), isNot(BalanceLevel.low));
    final imb = b.imbalances();
    expect(imb.map((i) => i.strong), contains('Brust'));
  });

  test('Balance: Neueinsteiger wird nicht durch 4 Wochen geteilt', () {
    final now = _t0.add(const Duration(days: 14));
    final b = balance([_s(_t0, [_log('Bankdrücken', 20)])], now, (_) => null);
    expect(b.weeks, closeTo(2, 0.01));
    expect(b.perWeek[Muscle.chest], closeTo(10, 0.01));
  });

  test('Vorschlag für einen Muskel, der zu kurz kommt', () {
    final ex = [
      Exercise(name: 'Wadenheben', group: MuscleGroup.beine, repMin: 10, repMax: 15, step: 2.5, startWeight: 20),
      Exercise(name: 'Latzug', group: MuscleGroup.ruecken, repMin: 8, repMax: 12, step: 2.5, startWeight: 40),
    ];
    expect(suggestionFor(Muscle.calves, ex, null)?.exercise.name, 'Wadenheben');
    expect(suggestionFor(Muscle.chest, ex, null), null);
  });

  test('Finger auf der Pulskurve: Puls und was gerade lief', () {
    final s = _s(_t0, [
      ExerciseLog(exercise: 'Bankdrücken', warmupStart: _t0, sets: [
        SetEntry(reps: 8, weight: 50, done: true, durationSec: 30, finishedAt: _t0.add(const Duration(seconds: 150))),
        SetEntry(reps: 8, weight: 50, done: true, durationSec: 30, finishedAt: _t0.add(const Duration(seconds: 300))),
      ]),
      ExerciseLog(exercise: 'Latzug', warmupStart: _t0.add(const Duration(seconds: 400)), sets: [
        SetEntry(reps: 8, weight: 50, done: true, durationSec: 30, finishedAt: _t0.add(const Duration(seconds: 500))),
      ]),
    ])..hr.addAll([0, 90, 10, 95, 130, 140, 140, 150]);
    final st = timeline(s);
    expect(stepLabelAt(st, 60), 'Bankdrücken, Aufwärmen');
    expect(stepLabelAt(st, 135), 'Bankdrücken, Satz 1');
    expect(stepLabelAt(st, 200), 'Pause');
    expect(stepLabelAt(st, 280), 'Bankdrücken, Satz 2');
    expect(stepLabelAt(st, 350), 'Pause', reason: 'zwischen zwei Übungen');
    expect(stepLabelAt(st, 420), 'Latzug, Aufwärmen');
    expect(stepLabelAt(st, 900), 'Ende');
    final hr = heartRate(s);
    expect(hrAt(hr, 137), 150);
    expect(hrAt(hr, 4), 90);
    expect(hrAt(hr, 70), null, reason: 'kein Wert in der Nähe');
  });
}
