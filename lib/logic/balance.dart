import '../data/catalog.dart';
import '../data/models.dart';
import 'muscles.dart';

/// Einschätzung je Muskel.
enum BalanceLevel {
  low('zu wenig'),
  someLow('etwas wenig'),
  good('gut'),
  high('viel');

  const BalanceLevel(this.label);
  final String label;
}

/// Muskeln, die bei vielen Übungen ohnehin mitarbeiten: niedrigere
/// Richtwerte, nie „zu wenig“.
const minorMuscles = {Muscle.forearms, Muscle.traps, Muscle.lowerback, Muscle.adductors, Muscle.obliques};

/// Gegenspieler, deren Verhältnis zählt.
const antagonists = [
  ('Brust', [Muscle.chest], 'Rücken', [Muscle.lats, Muscle.upperback]),
  ('Oberschenkel vorn', [Muscle.quads], 'Beinbeuger', [Muscle.hamstrings]),
  ('Bizeps', [Muscle.biceps], 'Trizeps', [Muscle.triceps]),
];

BalanceLevel levelFor(Muscle m, double perWeek) {
  if (minorMuscles.contains(m)) {
    return perWeek < 3 ? BalanceLevel.someLow : (perWeek > 20 ? BalanceLevel.high : BalanceLevel.good);
  }
  if (perWeek < 6) return BalanceLevel.low;
  if (perWeek < 10) return BalanceLevel.someLow;
  if (perWeek <= 20) return BalanceLevel.good;
  return BalanceLevel.high;
}

class Balance {
  Balance(this.perWeek, this.weeks, this.sessionCount);

  /// Sätze pro Woche je Muskel (alle Muskeln, auch 0).
  final Map<Muscle, double> perWeek;
  final double weeks;
  final int sessionCount;

  BalanceLevel level(Muscle m) => levelFor(m, perWeek[m] ?? 0);

  List<Muscle> where(BalanceLevel l) =>
      [for (final m in Muscle.values) if (level(m) == l) m]..sort((a, b) => perWeek[a]!.compareTo(perWeek[b]!));

  /// Deutliches Ungleichgewicht zwischen Gegenspielern (Faktor 1,5).
  List<({String strong, double a, String weak, double b})> imbalances() {
    final out = <({String strong, double a, String weak, double b})>[];
    double sum(List<Muscle> ms) => ms.fold(0.0, (x, m) => x + perWeek[m]!) / ms.length;
    for (final (na, ma, nb, mb) in antagonists) {
      final a = sum(ma), b = sum(mb);
      if (a >= 6 && a > b * 1.5) out.add((strong: na, a: a, weak: nb, b: b));
      if (b >= 6 && b > a * 1.5) out.add((strong: nb, a: b, weak: na, b: a));
    }
    return out;
  }
}

/// Sätze pro Woche über die letzten 4 Wochen. Hauptmuskel voll, Hilfsmuskel
/// halb; Übungen mit Rückmeldung „Leicht“ zählen halb (weit weg vom Limit).
Balance balance(List<Session> sessions, DateTime now, MuscleGroup? Function(String) groupOf) {
  final from = now.subtract(const Duration(days: 28));
  final recent = sessions.where((s) => s.start.isAfter(from)).toList();
  final first = sessions.isEmpty ? now : sessions.map((s) => s.start).reduce((a, b) => a.isBefore(b) ? a : b);
  // Wer erst seit 2 Wochen trainiert, wird nicht durch 4 geteilt.
  final weeks = (now.difference(first.isAfter(from) ? first : from).inHours / (24 * 7)).clamp(1.0, 4.0);
  final total = {for (final m in Muscle.values) m: 0.0};
  for (final s in recent) {
    for (final it in s.items) {
      final f = it.rating == Rating.leicht ? 0.5 : 1.0;
      muscleLoad([it], groupOf).forEach((m, v) => total[m] = total[m]! + v * f);
    }
  }
  return Balance({for (final e in total.entries) e.key: e.value / weeks}, weeks, recent.length);
}

/// Vorschlag für einen Muskel, der zu kurz kommt: eine Übung aus der Liste
/// (bevorzugt ausgewählte) und der Trainingstag, an dem sie dran ist.
({Exercise exercise, DayType? day})? suggestionFor(Muscle m, List<Exercise> exercises, String? planId) {
  final fits = [for (final e in exercises) if (musclesFor(e.name, e.group).main.contains(m)) e]
    ..sort((a, b) => (b.selected ? 1 : 0) - (a.selected ? 1 : 0));
  if (fits.isEmpty) return null;
  final e = fits.first;
  final days = planId == null ? const <DayType>[] : planById(planId).days;
  return (exercise: e, day: days.length > 1 ? days.where((d) => d.matches(e)).firstOrNull : null);
}
