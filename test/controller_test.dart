import 'package:flutter_test/flutter_test.dart';
import 'package:satzweise/data/models.dart';
import 'package:satzweise/data/store.dart';
import 'package:satzweise/logic/coach.dart';
import 'package:satzweise/logic/controller.dart';
import 'package:satzweise/logic/workout.dart';
import 'package:satzweise/platform/lock_screen.dart';

void main() {
  late DateTime t;
  late MemoryStore store;
  late AppController c;

  Future<void> boot() async {
    c = AppController(store: store, now: () => t);
    await c.load();
  }

  setUp(() async {
    t = DateTime(2026, 11, 26, 17, 0);
    store = MemoryStore();
    await boot();
  });

  tearDown(() => c.dispose());

  void pass(int sec) => t = t.add(Duration(seconds: sec));

  /// Ein Satz: starten (aus Aufwärmen oder Pause), beenden, eintragen, weiter.
  void oneSet({bool end = false}) {
    c.startSet();
    c.completeSet();
    end ? c.endExercise() : c.continueSets();
  }

  test('neuer Ablauf: Aufwärmen, Satz, Eintragen mit laufender Pause, Pause, Satz', () {
    c.startWorkout('limbs');
    c.pickExercise('Kniebeuge');
    final w = c.workout!;
    expect(w.phase, Phase.warmup);
    expect(w.sets.single.weight, 50, reason: 'erster Satz ist geplant');
    pass(120);
    expect(w.warmupElapsedSec(c.now), 120);

    c.startSet();
    expect(w.phase, Phase.set);
    pass(40);
    expect(w.setElapsedSec(c.now), 40);

    c.completeSet();
    expect(w.phase, Phase.log, reason: 'nach dem Satz wird eingetragen');
    expect(w.sets.first.durationSec, 40);
    expect(w.resting(c.now), isTrue, reason: 'die Pause läuft schon beim Eintragen');
    c.changeReps(2);
    expect(w.sets.first.reps, 7, reason: 'Eintragen ändert den eben beendeten Satz');
    pass(20);
    c.continueSets();
    expect(w.phase, Phase.rest);
    expect(w.sets, hasLength(2));
    expect(w.sets[1].reps, 7, reason: 'nächster Satz vorbelegt mit dem eingetragenen');
    expect(w.restRemaining(c.now), 70);

    var buzzed = 0;
    c.onRestFinished = () => buzzed++;
    pass(70);
    c.tick();
    expect(buzzed, 1);
    expect(w.phase, Phase.set, reason: 'Pause abgelaufen: Satz 2 beginnt von selbst');
    expect(w.setStartedAt, t);
    c.tick();
    expect(buzzed, 1);

    c.completeSet();
    pass(90);
    c.tick();
    expect(w.phase, Phase.set, reason: 'auch ohne Eintragen geht es weiter, mit den vorbelegten Werten');
    expect(w.sets, hasLength(3));
    expect(buzzed, 2);

    c.completeSet();
    c.endExercise();
    expect(w.phase, Phase.feedback);
    expect(w.sets, hasLength(3));

    c.rate(Rating.leicht);
    expect(w.phase, Phase.next, reason: 'nach der Rückmeldung direkt zur nächsten Übung');
    expect(c.exercise('Kniebeuge').nextWeight, 52.5);
    expect(w.recommendationReason, contains('Kniebeuge: nächstes Mal 52,5 kg'));

    pass(120);

    c.finishWorkout();
    pass(600);
    final total = c.workout!.elapsedSec(c.now);
    pass(120);
    c.saveWorkout();
    expect(c.sessions.single.durationSec, total);
    expect(c.sessions.single.items.single.sets.map((s) => s.reps), [7, 7, 7]);
  });

  test('Pause beenden startet sofort den nächsten Satz', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    oneSet();
    expect(c.workout!.phase, Phase.rest);
    c.skipRest();
    expect(c.workout!.phase, Phase.set);
    expect(c.workout!.restEndsAt, isNull);
  });

  test('Eintragen nach abgelaufener Pause startet den Satz direkt', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    c.startSet();
    c.completeSet();
    pass(30);
    c.adjustRest(-60);
    c.continueSets();
    expect(c.workout!.phase, Phase.set);
  });

  test('Zurück nimmt Schritte nacheinander zurück, auch das Speichern', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    c.startSet();
    c.completeSet();
    final before = c.workout!.sets.first.reps;
    c.changeReps(1);
    expect(c.undoLabel, 'Wiederholung +1');
    c.undo();
    expect(c.workout!.sets.first.reps, before);
    c.undo();
    expect(c.workout!.phase, Phase.set);
    c.undo();
    expect(c.workout!.phase, Phase.warmup);

    oneSet(end: true);
    c.rate(Rating.passend);
    pass(120);
    c.finishWorkout();
    pass(120);
    c.saveWorkout();
    expect(c.sessions, hasLength(1));
    c.undo();
    expect(c.sessions, isEmpty);
    c.undo();
    c.undo();
    expect(c.workout!.phase, Phase.feedback);
    expect(c.exercise('Bankdrücken').nextWeight, isNull);
  });

  test('Pausenzeit: Standard aus Einstellungen, im Training ±15 s', () {
    c.setDefaultRest(120);
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    expect(c.workout!.restSec, 120);
    c.adjustRest(-15);
    expect(c.workout!.restSec, 105);
    expect(c.settings.restSec, 120);
    c.startSet();
    c.completeSet();
    expect(c.workout!.restRemaining(c.now), 105);
    c.adjustRest(15);
    expect(c.workout!.restRemaining(c.now), 120);
  });

  test('Gewicht beim Eintragen ändern gilt auch für den nächsten Satz', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    c.startSet();
    c.completeSet();
    c.changeWeight(1);
    c.continueSets();
    expect(c.workout!.sets.map((s) => s.weight), [42.5, 42.5]);
  });

  test('Gerät und Notiz landen im Training und optional als Standard', () {
    c.startWorkout('limbs');
    c.pickExercise('Beinpresse');
    c.setMachine('15', 'hinten links');
    oneSet(end: true);
    c.rate(Rating.passend);
    expect(c.workout!.items.single.machine, '15');
    expect(c.exercise('Beinpresse').machine, '');
    c.pickExercise('Kniebeuge');
    c.setMachine('2', '');
    c.saveMachineAsDefault();
    expect(c.exercise('Kniebeuge').machine, '2');
  });

  test('eigene Übung anlegen mit Prüfungen', () {
    expect(c.addCustomExercise(name: ' ', group: MuscleGroup.beine, repMin: 8, repMax: 12, startWeight: 20, step: 2.5),
        isNotNull);
    expect(c.addCustomExercise(name: 'kniebeuge', group: MuscleGroup.beine, repMin: 8, repMax: 12, startWeight: 20, step: 2.5),
        contains('gibt es schon'));
    expect(
        c.addCustomExercise(name: 'Zercher Squat', group: MuscleGroup.beine, repMin: 12, repMax: 8, startWeight: 20, step: 2.5),
        isNotNull);
    expect(
        c.addCustomExercise(
            name: 'Zercher  Squat', group: MuscleGroup.beine, repMin: 6, repMax: 8, startWeight: 40, step: 2.5, machine: 'R1'),
        isNull);
    final e = c.exercise('Zercher Squat');
    expect(e.selected && e.custom, isTrue);
    expect(e.machine, 'R1');
  });

  test('laufendes Training übersteht einen Neustart der App', () async {
    c.startWorkout('limbs');
    c.pickExercise('Kniebeuge');
    c.startSet();
    c.completeSet();
    c.continueSets();
    await Future<void>.delayed(Duration.zero);
    c.dispose();
    pass(30);
    await boot();
    final w = c.workout!;
    expect(w.exercise, 'Kniebeuge');
    expect(w.phase, Phase.rest);
    expect(w.restRemaining(c.now), 60);
  });

  test('neue Sätze übernehmen die Wiederholungen vom letzten Mal, Satz für Satz', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    for (final delta in [2, -1, -1, 0]) {
      c.startSet();
      c.completeSet();
      c.changeReps(delta);
      c.continueSets();
    }
    c.endExercise();
    c.rate(Rating.passend);
    expect(c.workout!.items.single.sets.map((s) => s.reps), [8, 7, 6, 6]);
    pass(120);
    c.finishWorkout();
    pass(120);
    c.saveWorkout();

    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    final w = c.workout!;
    expect(w.lastReps, [8, 7, 6, 6]);
    expect(w.sets.single.reps, 8);
    c.startSet();
    c.completeSet();
    c.continueSets();
    expect(w.sets.last.reps, 7);
  });

  test('Ton am Pausenende ist eine Einstellung', () {
    expect(c.settings.restSound, isFalse);
    c.setRestSound(true);
    expect(c.toJson()['settings'], {'restSec': 90, 'restSound': true});
  });

  test('Training löschen setzt die Gewichtsvorgabe zurück', () {
    void train(Rating r) {
      c.startWorkout('torso');
      c.pickExercise('Bankdrücken');
      oneSet(end: true);
      c.rate(r);
      pass(120);
      c.finishWorkout();
      pass(60);
      pass(120);
      c.saveWorkout();
      pass(3600);
    }

    train(Rating.passend);
    expect(c.exercise('Bankdrücken').nextWeight, 40);
    train(Rating.leicht);
    expect(c.exercise('Bankdrücken').nextWeight, 42.5);
    c.deleteSession(c.sessions.last.id);
    expect(c.exercise('Bankdrücken').nextWeight, 40);
    c.deleteSession(c.sessions.single.id);
    expect(c.exercise('Bankdrücken').nextWeight, isNull);
    expect(c.canUndo, isFalse);
  });

  test('Studio und daheim: Ort wird gespeichert, daheim nur passende Übungen', () {
    c.startWorkout('torso', place: Place.home);
    for (final n in c.suggestions(max: 3).map((s) => s.exercise)) {
      expect(c.exercise(n).home, isTrue, reason: '$n muss daheim gehen');
    }
    c.pickExercise('Liegestütze');
    oneSet(end: true);
    c.rate(Rating.passend);
    pass(120);
    c.finishWorkout();
    pass(120);
    c.saveWorkout();
    expect(c.sessions.single.place, Place.home);
  });

  test('Körpergewicht: kein Zusatzgewicht von selbst', () {
    c.startWorkout('torso', place: Place.home);
    c.pickExercise('Liegestütze');
    c.startSet();
    c.completeSet();
    for (var i = 0; i < 12; i++) {
      c.changeReps(1);
    }
    c.endExercise();
    c.rate(Rating.leicht);
    expect(c.exercise('Liegestütze').nextWeight, 0);
    expect(c.workout!.recommendationReason, contains('Zusatzgewicht'));
  });

  test('Gewicht von Hand eintragen, mit Zurück', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    c.setWeight(43.75);
    expect(c.workout!.sets.single.weight, 43.75);
    c.undo();
    expect(c.workout!.sets.single.weight, 40);
    c.setWeight(-5);
    expect(c.workout!.sets.single.weight, 40);
  });

  test('gespeicherte Daten älterer Versionen bekommen die neuen Übungen', () async {
    final old = c.toJson();
    old['exercises'] = [
      for (final e in (old['exercises'] as List).cast<Map<String, dynamic>>())
        if (e['name'] != 'Liegestütze' && e['name'] != 'Crunches') {...e}..remove('home')..remove('bodyweight'),
    ];
    final c2 = AppController(store: MemoryStore(old), now: () => t);
    await c2.load();
    expect(c2.tryExercise('Liegestütze')?.bodyweight, isTrue);
    expect(c2.exercise('Rudern Kurzhantel').home, isTrue);
    c2.dispose();
  });

  test('Zurück nach abgelaufener Pause legt keine doppelten Sätze an', () {
    c.startWorkout('torso');
    c.pickExercise('Latzug');
    c.startSet();
    c.completeSet();
    pass(200);
    c.tick();
    final w = c.workout!;
    expect(w.phase, Phase.set, reason: 'Pause vorbei: nächster Satz läuft von selbst');
    expect(w.sets, hasLength(2));

    c.undo();
    final u = c.workout!;
    expect(u.phase, Phase.log, reason: 'Zurück landet beim Eintragen');
    expect(u.sets, hasLength(1));
    expect(u.restEndsAt, isNull, reason: 'abgelaufene Pause startet nicht gleich wieder');
    for (var i = 0; i < 3; i++) {
      pass(30);
      c.tick();
    }
    expect(c.workout!.phase, Phase.log);
    expect(c.workout!.sets, hasLength(1));

    c.endExercise();
    c.rate(Rating.passend);
    expect(c.workout!.items.single.sets, hasLength(1));
  });

  test('Zurück nach dem Löschen holt das Training wieder', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    oneSet(end: true);
    c.rate(Rating.leicht);
    pass(120);
    c.finishWorkout();
    pass(120);
    c.saveWorkout();
    final before = c.exercise('Bankdrücken').nextWeight;
    final gone = c.deleteSession(c.sessions.single.id)!;
    expect(c.sessions, isEmpty);
    expect(c.exercise('Bankdrücken').nextWeight, isNull);
    c.restoreSession(gone.session, gone.nextWeights);
    expect(c.sessions, hasLength(1));
    expect(c.exercise('Bankdrücken').nextWeight, before);
  });

  test('einzelnen Satz aus einem gespeicherten Training löschen', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    oneSet();
    c.skipRest();
    c.completeSet();
    c.endExercise();
    c.rate(Rating.passend);
    pass(120);
    c.finishWorkout();
    pass(120);
    c.saveWorkout();
    final id = c.sessions.single.id;
    expect(c.sessions.single.items.single.sets, hasLength(2));
    c.deleteSetFromSession(id, 0, 1);
    expect(c.sessions.single.items.single.sets, hasLength(1));
    c.deleteSetFromSession(id, 0, 0);
    expect(c.sessions, isEmpty, reason: 'ohne Sätze bleibt nichts übrig');
  });

  test('Pause wird pro Übung fürs nächste Mal gemerkt', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    expect(c.workout!.restSec, 90);
    c.adjustRest(30);
    c.pickExercise('Latzug');
    expect(c.workout!.restSec, 90, reason: 'andere Übung: Standard');
    c.pickExercise('Bankdrücken');
    expect(c.workout!.restSec, 120);
  });

  test('unter 1 Minute wird nicht gespeichert', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    oneSet(end: true);
    c.rate(Rating.leicht);
    c.finishWorkout();
    expect(c.saveWorkout(), isFalse);
    expect(c.sessions, isEmpty);
    expect(c.lastEnd, 'cancelled');
    expect(c.exercise('Bankdrücken').nextWeight, isNull, reason: 'verworfen zählt nicht');
  });

  test('Verwerfen fragt auf Sperrbildschirm und Uhr nach', () {
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    oneSet(end: true);
    c.rate(Rating.passend);
    pass(600);
    pass(120);
    c.finishWorkout();
    runLockAction(c, 'discard');
    expect(lockContent(c)!.title, 'Wirklich verwerfen?');
    runLockAction(c, 'discardNo');
    expect(c.workout, isNotNull);
    runLockAction(c, 'discard');
    runLockAction(c, 'discardYes');
    expect(c.workout, isNull);
    expect(c.sessions, isEmpty);
    expect(c.lastEnd, 'cancelled');
  });

  test('Puls von der Uhr landet im Training, auch nachgeschickt', () {
    c.startWorkout('torso');
    final t0 = c.now.millisecondsSinceEpoch ~/ 1000;
    runLockAction(c, 'hr:${t0 + 60}:10:100,0,110');
    runLockAction(c, 'hr:$t0:10:90,95');
    expect(c.workout!.hr, [0, 90, 10, 95, 60, 100, 80, 110]);
    c.pickExercise('Bankdrücken');
    oneSet(end: true);
    c.rate(Rating.passend);
    pass(300);
    c.finishWorkout();
    c.saveWorkout();
    expect(c.sessions.single.items.single.warmupStart, isNotNull);
    runLockAction(c, 'hr:${t0 + 290}:10:120');
    expect(c.sessions.single.hr.sublist(c.sessions.single.hr.length - 2), [290, 120]);
  });

  test('Körpergewicht: Gewicht auch ins Minus (Unterstützung durch Band)', () {
    c.startWorkout('gk');
    c.pickExercise('Klimmzüge');
    c.startSet();
    c.completeSet();
    final s = c.workout!.currentSet!;
    expect(s.weight, 0);
    c.changeWeight(-1);
    c.changeWeight(-1);
    expect(s.weight, -5);
    expect(setLabel(c.exercise('Klimmzüge'), s.reps, s.weight), '${s.reps} Wdh. − 5 kg');
    c.setWeight(-20);
    expect(s.weight, -20);
    expect(s.volume, 0, reason: 'Unterstützung zählt nicht als bewegte Masse');
    // Ohne Körpergewicht bleibt es bei 0 als Untergrenze.
    c.endExercise();
    c.rate(Rating.passend);
    c.pickExercise('Bankdrücken');
    c.startSet();
    c.completeSet();
    c.setWeight(-5);
    expect(c.workout!.currentSet!.weight, greaterThanOrEqualTo(0));
  });

  test('Empfehlung mit Unterstützung bleibt im Minus', () {
    final e = c.exercise('Klimmzüge');
    final r = recommend(e, [SetEntry(reps: 6, weight: -10, done: true), SetEntry(reps: 5, weight: -10, done: true)], Rating.passend);
    expect(r.weight, -10);
  });

  test('Übung in lbs: Anzeige und Eingabe in Pfund, gespeichert in kg', () {
    final e = c.exercise('Bankdrücken');
    e.nextWeight = 40;
    c.editExercise('Bankdrücken', machine: '', note: '', lbs: true);
    expect(e.lbs, isTrue);
    expect(toUnit(e, e.step), closeTo(5, 0.001), reason: '2,5 kg werden zu 5 lbs');
    expect(toUnit(e, e.nextWeight!), closeTo(90, 0.001), reason: '40 kg = 88,2 lbs, gerundet auf 5 lbs');
    expect(weightText(e, e.nextWeight!), '90 lbs');
    c.startWorkout('torso');
    c.pickExercise('Bankdrücken');
    c.startSet();
    c.completeSet();
    c.setWeight(fromUnit(e, 100));
    c.changeWeight(1);
    expect(fmtW(e, c.workout!.currentSet!.weight), '105 lbs');
    expect(setLabel(e, 8, c.workout!.currentSet!.weight), '8 × 105 lbs');
    // Zurück auf kg: glatte kg-Werte.
    c.editExercise('Bankdrücken', machine: '', note: '', lbs: false);
    expect(e.step, 2.5);
    expect(fmtW(e, e.nextWeight!), '40 kg');
  });

  test('eigene Übung in lbs und mit Unterstützung anlegen', () {
    expect(c.addCustomExercise(name: 'Dips Band', group: MuscleGroup.brust, repMin: 6, repMax: 10, startWeight: -20, step: 5,
        bodyweight: true, lbs: true), isNull);
    final e = c.exercise('Dips Band');
    expect(weightText(e, e.startWeight), 'KG − 20 lbs');
    expect(e.startWeight, closeTo(-9.07, 0.01));
    expect(c.addCustomExercise(name: 'Presse X', group: MuscleGroup.beine, repMin: 6, repMax: 10, startWeight: -20, step: 5),
        isNotNull, reason: 'ohne Körpergewicht kein Minus');
  });
}
