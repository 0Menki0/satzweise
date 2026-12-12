import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Speicherort für den App-Stand. Die App hält alles als ein JSON-Dokument;
/// für die zu erwartende Datenmenge (einige hundert Trainings) reicht das und
/// ein laufendes Training übersteht so jeden Neustart.
abstract class Store {
  Future<Map<String, dynamic>?> load();
  Future<void> save(Map<String, dynamic> data);
}

class MemoryStore implements Store {
  MemoryStore([this.data]);
  Map<String, dynamic>? data;

  @override
  Future<Map<String, dynamic>?> load() async =>
      data == null ? null : jsonDecode(jsonEncode(data)) as Map<String, dynamic>;

  @override
  Future<void> save(Map<String, dynamic> d) async => data = jsonDecode(jsonEncode(d)) as Map<String, dynamic>;
}

class FileStore implements Store {
  FileStore([this.dir]);

  /// Ordner für Tests; sonst der App-Ordner.
  final Directory? dir;

  Future<File> _file() async {
    final d = dir ?? await getApplicationSupportDirectory();
    return File('${d.path}/satzweise.json');
  }

  Future<void> _queue = Future.value();

  /// Liest den Stand. Ist die Datei beschädigt (alte Versionen konnten zwei
  /// Speichervorgänge ineinander schreiben), wird der vollständige Teil am
  /// Anfang gerettet; sonst die Sicherung vom letzten erfolgreichen Start.
  /// Die beschädigte Datei bleibt als Kopie liegen.
  @override
  Future<Map<String, dynamic>?> load() async {
    final f = await _file();
    final bak = File('${f.path}.bak');
    if (!await f.exists()) return await bak.exists() ? decodeLenient(await bak.readAsString()) : null;
    final text = await f.readAsString();
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      await f.copy(bak.path);
      return j;
    } catch (_) {
      await f.copy('${f.path}.kaputt-${DateTime.now().millisecondsSinceEpoch}');
      final j = decodeLenient(text) ?? (await bak.exists() ? decodeLenient(await bak.readAsString()) : null);
      if (j == null) throw const FormatException('Gespeicherte Daten nicht lesbar');
      return j;
    }
  }

  /// Speichert nacheinander, nie zwei Vorgänge gleichzeitig. Zuerst in eine
  /// Zwischendatei, dann umbenennen, damit ein Absturz keine halbe Datei
  /// hinterlässt.
  @override
  Future<void> save(Map<String, dynamic> data) {
    final text = jsonEncode(data);
    final next = _queue.then((_) async {
      final f = await _file();
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(f.path);
    });
    _queue = next.catchError((_) {});
    return next;
  }
}

/// JSON lesen; hängt hinter dem ersten vollständigen Objekt Datenmüll, gilt
/// nur das Objekt. null, wenn auch das nicht lesbar ist.
Map<String, dynamic>? decodeLenient(String text) {
  try {
    return jsonDecode(text) as Map<String, dynamic>;
  } catch (_) {}
  var depth = 0;
  var inStr = false, esc = false;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    if (inStr) {
      if (esc) {
        esc = false;
      } else if (ch == '\\') {
        esc = true;
      } else if (ch == '"') {
        inStr = false;
      }
    } else if (ch == '"') {
      inStr = true;
    } else if (ch == '{' || ch == '[') {
      depth++;
    } else if (ch == '}' || ch == ']') {
      depth--;
      if (depth == 0) {
        try {
          return jsonDecode(text.substring(0, i + 1)) as Map<String, dynamic>;
        } catch (_) {
          return null;
        }
      }
    }
  }
  return null;
}
