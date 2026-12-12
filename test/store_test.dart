import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:satzweise/data/store.dart';
import 'package:satzweise/logic/controller.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('satzweise'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('viele gleichzeitige Speichervorgänge hinterlassen eine lesbare Datei', () async {
    final s = FileStore(dir);
    for (var r = 0; r < 30; r++) {
      await Future.wait([
        for (var i = 0; i < 5; i++) s.save({'x': List.filled(5000 + ((r * 7 + i * 13) % 20) * 1000, i)})
      ]);
      final f = File('${dir.path}/satzweise.json');
      expect(() => jsonDecode(f.readAsStringSync()), returnsNormally);
      expect((jsonDecode(f.readAsStringSync())['x'] as List).first, 4, reason: 'der letzte Stand gewinnt');
    }
  });

  test('beschädigte Datei: vollständiger Anfang wird gerettet, Kopie bleibt', () async {
    final f = File('${dir.path}/satzweise.json');
    f.writeAsStringSync('${jsonEncode({'a': 1, 'b': 'x}y"z'})}a"}, 3, 4]}');
    final j = await FileStore(dir).load();
    expect(j, {'a': 1, 'b': 'x}y"z'});
    expect(dir.listSync().where((e) => e.path.contains('kaputt')), hasLength(1));
  });

  test('ganz unlesbar: Sicherung vom letzten Start wird genommen', () async {
    final f = File('${dir.path}/satzweise.json');
    f.writeAsStringSync(jsonEncode({'ok': true}));
    await FileStore(dir).load(); // legt .bak an
    f.writeAsStringSync('{"ok": tr');
    expect(await FileStore(dir).load(), {'ok': true});
  });

  test('unlesbare Einträge werden übersprungen, die App startet trotzdem', () async {
    final c = AppController(store: MemoryStore());
    await c.load();
    final good = c.toJson();
    (good['sessions'] as List).add({'kaputt': true});
    final c2 = AppController(store: MemoryStore(jsonDecode(jsonEncode(good)) as Map<String, dynamic>));
    await c2.load();
    expect(c2.loaded, true);
    expect(c2.sessions, isEmpty);
  });

  test('nicht lesbar: Fehlermeldung statt endlosem Laden, nichts wird überschrieben', () async {
    final f = File('${dir.path}/satzweise.json');
    f.writeAsStringSync('Müll');
    final c = AppController(store: FileStore(dir));
    await c.load();
    expect(c.loaded, false);
    expect(c.loadError, isNotNull);
    c.setAskDiscard(true);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(f.readAsStringSync(), 'Müll');
  });
}
