// Satzweise für Garmin-Uhren (Venu 2).
//
// Ablauf wie in der Handy-App: Ort → Trainingsart → Übung → Aufwärmen →
// Satz → Satz eintragen (Pause läuft) → Pause → Satz … → Übung beenden →
// Rückmeldung → Übung …
//
// Die Uhr zeigt den Stand vom Handy und schickt jeden Knopfdruck dorthin.
// Aufwärmen, Satz, Eintragen und Pause rechnet sie selbst weiter, damit sie
// auch ohne Verbindung bedienbar bleibt; was nicht ankommt, wird gesammelt
// und nachgeschickt. Das Training zeichnet sie als Garmin-Aktivität
// „Krafttraining“ auf (ohne GPS); sie geht wie gewohnt an Garmin Connect und
// weiter an Strava.

import Toybox.Activity;
import Toybox.ActivityRecording;
import Toybox.Application;
import Toybox.Application.Storage;
import Toybox.Attention;
import Toybox.Communications;
import Toybox.FitContributor;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

(:debug) const DEMO_MODE = "set";

class SatzweiseApp extends Application.AppBase {
    // Letzter Stand vom Handy (oder lokal fortgeschrieben).
    var state as Dictionary? = null;
    // Knopfdrücke, die noch nicht beim Handy angekommen sind, je mit
    // laufender Nummer, damit das Handy doppelt Angekommenes verwirft.
    var queue as Array<Dictionary> = [] as Array<Dictionary>;
    private var _seq as Number = 0;
    private var _sid as Number = 0;
    // Sendeversuche ohne Verbindung mit wachsendem Abstand (5 s … 60 s).
    private var _retryAt as Number = 0;
    private var _retryDelay as Number = 5;
    // Nach dem Speichern schließt sich die App von selbst (Akku).
    var exitAt as Number = 0;
    var ended as String? = null;
    var lastInput as Number = 0;
    // Zuletzt Nachricht vom Handy (für das Beenden eines verwaisten Trainings).
    var lastPhone as Number = 0;
    var sending as Boolean = false;
    // Seit wann die aktuelle Sendung unterwegs ist. Antwortet Garmin Connect
    // nicht (z. B. Handy startet neu), gilt sie nach 20 s als gescheitert.
    private var _sendingSince as Number = 0;
    // Nummer der Sendung: eine verspätete Antwort auf eine abgelaufene
    // Sendung darf nicht den nächsten Eintrag aus der Liste nehmen.
    private var _sendGen as Number = 0;
    // Sendungen, auf die Garmin Connect noch nicht geantwortet hat (auch
    // abgelaufene). Nie mehr als 3 auf einmal, sonst läuft der Speicher
    // für Nachrichten voll.
    private var _open as Number = 0;
    private var _openSince as Number = 0;
    var connected as Boolean = false;
    var session as ActivityRecording.Session? = null;
    var restFinishedAt as Number = 0;
    // Start ohne Training: gewählter Ort (null = noch nicht gewählt).
    var pickedPlace as String? = null;
    // Zuletzt von der Uhr gewählter Trainingsstart. War die Handy-App zu,
    // ging er womöglich verloren: meldet sich das Handy danach mit „kein
    // Training“, wird er einmal nachgeschickt.
    private var _go as String? = null;
    private var _goAt as Number = 0;
    // Testbuild mit Beispieldaten: nichts ans Handy senden.
    var demoMode as Boolean = false;
    private var _fExercise as FitContributor.Field? = null;
    private var _fReps as FitContributor.Field? = null;
    private var _fWeight as FitContributor.Field? = null;
    private var _timer as Timer.Timer? = null;
    private var _recStart as Number = 0;
    // Puls fürs Handy: alle 10 s ein Wert, gebündelt einmal pro Minute.
    private var _hrStart as Number = 0;
    private var _hr as Array<Number> = [] as Array<Number>;
    private var _hrNext as Number = 0;
    // Protokoll der letzten Schritte. Stürzt die App ab, wird es beim
    // nächsten Start ans Handy geschickt (dort unter Einstellungen zu sehen).
    private var _log as Array<String> = [] as Array<String>;
    private var _lastPhase as String = "";
    private var _aliveAt as Number = 0;

    function initialize() {
        AppBase.initialize();
    }

    function onStart(params as Dictionary?) as Void {
        reportCrash();
        var cached = Storage.getValue("idle");
        if (cached instanceof Dictionary) {
            state = cached;
        }
        if (Communications has :registerForPhoneAppMessages) {
            Communications.registerForPhoneAppMessages(method(:onPhone));
        }
        _sid = (now() % 1000000) * 1000 + (System.getTimer() % 1000);
        lastInput = now();
        lastPhone = now();
        demo();
        _timer = new Timer.Timer();
        _timer.start(method(:tick), 1000, true);
        hello();
    }

    function onStop(params as Dictionary?) as Void {
        if (_timer != null) {
            _timer.stop();
        }
        note("stop");
        cleanExit();
    }

    // ------------------------------------------------------------ Protokoll

    // Eine Zeile ins Protokoll: Uhrzeit, Ereignis, offene Sendungen,
    // belegter Speicher in KB.
    function note(what as String) as Void {
        try {
            var c = System.getClockTime();
            var st = System.getSystemStats();
            var line = c.hour.format("%02d") + ":" + c.min.format("%02d") + ":" + c.sec.format("%02d") + " " + what
                + " q" + queue.size().format("%d") + " m" + (st.usedMemory / 1024).format("%d");
            _log.add(line);
            if (_log.size() > 40) {
                _log = _log.slice(_log.size() - 40, null);
            }
            Storage.setValue("log", _log);
        } catch (e) {
            // Das Protokoll darf nie selbst stören.
        }
    }

    // Vor jedem gewollten Beenden: kein Absturz.
    function cleanExit() as Void {
        try {
            Storage.setValue("clean", true);
        } catch (e) {
        }
    }

    // Endete der letzte Lauf ohne cleanExit (Absturz), das alte Protokoll
    // ans Handy schicken.
    private function reportCrash() as Void {
        try {
            var old = Storage.getValue("log");
            var clean = Storage.getValue("clean");
            Storage.setValue("clean", false);
            Storage.setValue("log", [] as Array<String>);
            if (clean == false && old instanceof Array && old.size() > 0) {
                var txt = "";
                for (var i = 0; i < old.size(); i++) {
                    txt += (i > 0 ? "|" : "") + old[i];
                }
                if (txt.length() > 1800) {
                    txt = txt.substring(txt.length() - 1800, txt.length());
                }
                _seq += 1;
                queue.add({"a" => "log:" + txt, "n" => _seq});
            }
        } catch (e) {
        }
    }


    function getInitialView() {
        var view = new MainView(self);
        return [view, new MainDelegate(self, view)];
    }

    static function now() as Number {
        return Time.now().value();
    }

    // Werte vom Handy nie blind umwandeln: ein fehlender oder anders
    // getippter Wert (null, Long, Double) ließe die App sonst abstürzen.
    static function num(v, d as Number) as Number {
        if (v instanceof Number) {
            return v;
        }
        if (v instanceof Long || v instanceof Float || v instanceof Double) {
            return v.toNumber();
        }
        return d;
    }

    static function flt(v) as Float {
        if (v instanceof Number || v instanceof Long || v instanceof Float || v instanceof Double) {
            return v.toFloat();
        }
        return 0.0;
    }

    static function str(v, d as String) as String {
        return v instanceof String ? v : d;
    }

    function phase() as String {
        var s = state;
        if (s == null || s["idle"] == true) {
            return "idle";
        }
        return str(s["phase"], "next");
    }

    // ------------------------------------------------------------ Handy

    function hello() as Void {
        if (!demoMode) {
            Communications.transmit({"a" => "hello", "ts" => now()}, null, new HelloListener(self));
        }
    }

    function onPhone(msg as Communications.PhoneAppMessage) as Void {
        connected = true;
        lastPhone = now();
        var data = msg.data;
        if (!(data instanceof Dictionary)) {
            return;
        }
        // Solange eigene Knopfdrücke unterwegs sind, ist der Stand vom Handy
        // veraltet; der nächste kommt nach dem Nachschicken.
        if (queue.size() > 0) {
            flush();
            return;
        }
        if (data["idle"] == true && _go != null && now() - _goAt < 600) {
            var g = _go as String;
            _go = null;
            transmit(g);
            return;
        }
        state = data;
        var ph = phase();
        if (!ph.equals(_lastPhase)) {
            _lastPhase = ph;
            note("phone:" + ph);
        }
        if (data["idle"] == true) {
            try {
                Storage.setValue("idle", data);
            } catch (e) {
                // Nur ein Zwischenspeicher für den Start ohne Handy.
            }
            var e = data["ended"];
            if (e instanceof String && session != null) {
                endRecording(e.equals("saved"));
                ended = e;
                exitAt = now() + 8;
            }
        } else {
            _go = null;
            pickedPlace = null;
            startRecording();
        }
        WatchUi.requestUpdate();
    }

    function transmit(action as String) as Void {
        _seq += 1;
        queue.add({"a" => action, "n" => _seq});
        _retryAt = 0;
        flush();
    }

    function flush() as Void {
        if (demoMode || sending || queue.size() == 0) {
            return;
        }
        if (_open >= 3) {
            // Keine Antwort mehr seit 2 min: die alten Sendungen sind verloren.
            if (now() - _openSince < 120) {
                return;
            }
            _open = 0;
        }
        if (_open == 0) {
            _openSince = now();
        }
        _open += 1;
        sending = true;
        _sendingSince = now();
        _sendGen += 1;
        var q = queue[0];
        try {
            Communications.transmit({"a" => q["a"], "n" => q["n"], "sid" => _sid, "ts" => now()}, null, new SendListener(self, _sendGen));
        } catch (e) {
            _open -= 1;
            sent(false);
        }
    }

    // Offene Knopfdrücke ohne Puls und Protokoll: nur sie halten den Start
    // auf („Warte auf das Handy“) und das Schließen der App.
    function pendingTaps() as Number {
        var n = 0;
        for (var i = 0; i < queue.size(); i++) {
            var a = queue[i]["a"] as String;
            if (a.find("hr:") != 0 && a.find("log:") != 0) {
                n += 1;
            }
        }
        return n;
    }

    // Kurze Sendungen (z. B. der Puls jede Minute) nicht anzeigen.
    function sendingSlow() as Boolean {
        return sending && now() - _sendingSince >= 3;
    }

    function sentBy(gen as Number, ok as Boolean) as Void {
        _open = _open > 0 ? _open - 1 : 0;
        _openSince = now();
        if (gen == _sendGen && sending) {
            sent(ok);
        }
    }

    function sent(ok as Boolean) as Void {
        sending = false;
        connected = ok;
        if (ok) {
            _retryDelay = 5;
            queue = queue.slice(1, null);
            flush();
        } else {
            note("sendFail");
            _retryAt = now() + _retryDelay;
            _retryDelay = _retryDelay >= 30 ? 60 : _retryDelay * 2;
        }
        WatchUi.requestUpdate();
    }

    // ------------------------------------------------------------ Knöpfe

    // Führt einen Knopfdruck aus: lokal sofort sichtbar, dann ans Handy.
    function act(id as String) as Void {
        lastInput = now();
        note("tap:" + (id.length() > 20 ? id.substring(0, 20) : id));
        if (id.find("place:") == 0) {
            pickedPlace = id.substring(6, id.length());
            WatchUi.requestUpdate();
            return;
        }
        if (id.find("go:") == 0) {
            _go = id;
            _goAt = now();
        }
        applyLocal(id);
        transmit(id);
        WatchUi.requestUpdate();
    }

    function applyLocal(id as String) as Void {
        var s = state;
        if (s == null) {
            return;
        }
        if (id.equals("save")) {
            endRecording(true);
            return;
        }
        if (id.equals("discardYes")) {
            endRecording(false);
            return;
        }
        var set = s["set"];
        if (!(set instanceof Dictionary)) {
            return;
        }
        var p = phase();
        var t = now();
        if (id.equals("startSet") && (p.equals("warmup") || p.equals("rest"))) {
            lap(p.equals("warmup") ? "Aufwärmen" : "Pause", 0, 0.0);
            beginSet(s, t);
        } else if (id.equals("skip") && p.equals("rest")) {
            lap("Pause", 0, 0.0);
            beginSet(s, t);
        } else if (id.equals("done") && p.equals("set")) {
            // Garmin Connect bekommt immer kg.
            var kgW = "lbs".equals(set["unit"]) ? flt(set["w"]) * 0.45359237 : flt(set["w"]);
            lap(str(set["ex"], "Satz"), num(set["reps"], 0), kgW);
            s["phase"] = "log";
            s["restStartS"] = t;
            s["restEndS"] = t + num(set["rest"], 90);
            set["doneCount"] = num(set["doneCount"], 0) + 1;
        } else if (id.equals("cont") && p.equals("log")) {
            planNext(set);
            if (t < num(s["restEndS"], 0)) {
                s["phase"] = "rest";
            } else {
                lap("Pause", 0, 0.0);
                beginSet(s, t);
            }
        } else if (id.equals("end") && p.equals("log")) {
            s["phase"] = "feedback";
            s["title"] = str(set["ex"], "Übung") + ": Wie war's?";
            s["text"] = "";
            s["rows"] = [[{"id" => "rate:leicht", "label" => "Leicht"}, {"id" => "rate:passend", "label" => "Passend", "p" => true},
                {"id" => "rate:schwer", "label" => "Schwer"}]];
            s["wide"] = null;
        } else if (id.equals("repsMinus") && num(set["reps"], 0) > 0) {
            set["reps"] = num(set["reps"], 0) - 1;
        } else if (id.equals("repsPlus")) {
            set["reps"] = num(set["reps"], 0) + 1;
        } else if (id.equals("weightMinus")) {
            // Mit Körpergewicht auch ins Minus (Unterstützung, z. B. Band).
            var w = flt(set["w"]) - flt(set["step"]);
            set["w"] = (w < 0 && set["bw"] != true) ? 0.0 : w;
        } else if (id.equals("weightPlus")) {
            set["w"] = flt(set["w"]) + flt(set["step"]);
        } else if (id.equals("restPlus") && (p.equals("rest") || p.equals("log")) && num(s["restEndS"], 0) > 0) {
            s["restEndS"] = num(s["restEndS"], 0) + 15;
        } else if (id.equals("restMinus") && (p.equals("rest") || p.equals("log")) && num(s["restEndS"], 0) > 0) {
            s["restEndS"] = num(s["restEndS"], 0) - 15;
        }
    }

    private function beginSet(s as Dictionary, t as Number) as Void {
        s["phase"] = "set";
        s["setStartS"] = t;
        s["restEndS"] = 0;
    }

    // Nächster Satz: Gewicht wie eben, Wiederholungen wie beim letzten Mal.
    private function planNext(set as Dictionary) as Void {
        set["no"] = num(set["no"], 1) + 1;
        if (set["nextReps"] != null) {
            set["reps"] = set["nextReps"];
        }
    }

    // ------------------------------------------------------------ Takt

    function tick() as Void {
        var s = state;
        var p = phase();
        var restEnd = s != null ? num(s["restEndS"], 0) : 0;
        if (s != null && (p.equals("rest") || p.equals("log")) && restEnd > 0 && now() >= restEnd) {
            // Pause vorbei: nächster Satz beginnt, auch ohne Eintragen (dann
            // gelten die vorbelegten Werte). Uhr vibriert, auf Wunsch mit Ton.
            var set = s["set"];
            if (p.equals("log") && set instanceof Dictionary) {
                planNext(set);
            }
            note("restEnd");
            lap("Pause", 0, 0.0);
            beginSet(s, restEnd);
            restFinishedAt = now();
            if (Attention has :vibrate) {
                Attention.vibrate([new Attention.VibeProfile(100, 500), new Attention.VibeProfile(0, 200),
                    new Attention.VibeProfile(100, 500)] as Array<Attention.VibeProfile>);
            }
            if (s["sound"] == true && Attention has :playTone) {
                Attention.playTone(Attention.TONE_ALARM);
            }
        }
        sampleHeartRate();
        // Keine Antwort auf die Sendung: als gescheitert werten, sonst hängt
        // die Uhr für immer bei „sendet …“.
        if (sending && now() - _sendingSince > 20) {
            note("sendTimeout");
            sent(false);
        }
        // Lebenszeichen jede Minute (zeigt, ob der Speicher wächst).
        if (now() - _aliveAt >= 60) {
            _aliveAt = now();
            note("alive " + phase() + (session != null ? " rec" : ""));
        }
        // Ohne Verbindung mit wachsendem Abstand neu versuchen, sonst kostet
        // das ständige Funken Akku.
        if (queue.size() > 0 && !sending && now() >= _retryAt) {
            flush();
        }
        // Akku: nach dem Speichern und nach 3 min ohne Bedienung am
        // Startbildschirm schließt sich die App.
        var t = now();
        // Training läuft auf der Uhr, aber 30 min weder Bedienung noch
        // Nachricht vom Handy: vergessen. Speichern und schließen, statt
        // stundenlang weiter aufzuzeichnen.
        if (session != null && t - lastInput > 1800 && t - lastPhone > 1800) {
            note("orphanEnd");
            endRecording(true);
            cleanExit();
            System.exit();
        }
        if ((exitAt > 0 && t >= exitAt) || (p.equals("idle") && session == null && pendingTaps() == 0 && t - lastInput > 180)) {
            note("autoExit");
            cleanExit();
            System.exit();
        }
        // Nur neu zeichnen, wenn eine Uhr läuft.
        if (p.equals("warmup") || p.equals("set") || p.equals("log") || p.equals("rest") || exitAt > 0) {
            WatchUi.requestUpdate();
        } else if (t % 15 == 0) {
            WatchUi.requestUpdate();
        }
    }

    // ------------------------------------------------------------ Aufzeichnung

    // GPS: Die App hat absichtlich keine Berechtigung „Positioning“ mehr.
    // So kann die Aufzeichnung keine Strecke enthalten (keine Karte in
    // Garmin Connect/Strava), und das GPS kostet keinen Akku.

    // Eine Runde abschließen: Aufwärmen, Satz (mit Übung, Wiederholungen,
    // Gewicht) oder Pause – wie beim eingebauten Krafttraining.
    function lap(name as String, reps as Number, weight as Float) as Void {
        if (session == null) {
            return;
        }
        // Ein Fehler hier darf nie das Training abbrechen.
        try {
            if (_fExercise != null) {
                _fExercise.setData(fitText(name));
                _fReps.setData(reps < 0 ? 0 : (reps > 65000 ? 65000 : reps));
                _fWeight.setData(weight);
            }
            session.addLap();
        } catch (e) {
            note("lapErr");
        }
    }

    // Puls alle 10 s merken und einmal pro Minute ans Handy schicken (über
    // die Warteschlange, also auch nachgeschickt, wenn das Handy weg war).
    function sampleHeartRate() as Void {
        if (session == null || demoMode) {
            return;
        }
        var t = now();
        if (t < _hrNext) {
            return;
        }
        _hrNext = t + 10;
        if (_hr.size() == 0) {
            _hrStart = t;
        }
        var v = heartRate();
        _hr.add(v == null ? 0 : v);
        if (_hr.size() >= 6) {
            sendHeartRate();
        }
    }

    function sendHeartRate() as Void {
        if (_hr.size() == 0) {
            return;
        }
        var s = "hr:" + _hrStart.format("%d") + ":10:";
        for (var i = 0; i < _hr.size(); i++) {
            s += (i > 0 ? "," : "") + _hr[i].format("%d");
        }
        _hr = [] as Array<Number>;
        // Nicht unbegrenzt sammeln, wenn das Handy lange weg ist.
        var n = 0;
        for (var i = 0; i < queue.size(); i++) {
            if ((queue[i]["a"] as String).find("hr:") == 0) {
                n += 1;
            }
        }
        if (n < 90) {
            transmit(s);
        }
    }

    // Das Textfeld fasst 32 Byte. Umlaute brauchen 2 Byte, deshalb nach
    // Bytes kürzen, nicht nach Zeichen (sonst Absturz bei langen Namen).
    static function fitText(name as String) as String {
        var t = name;
        while (t.length() > 0 && t.toUtf8Array().size() > 31) {
            t = t.substring(0, t.length() - 1);
        }
        return t;
    }

    function startRecording() as Void {
        if (session != null || !(Toybox has :ActivityRecording)) {
            return;
        }
        var s = state;
        var name = s != null ? str(s["day"], "Krafttraining") : "Krafttraining";
        session = ActivityRecording.createSession({
            :name => name,
            :sport => Activity.SPORT_TRAINING,
            :subSport => Activity.SUB_SPORT_STRENGTH_TRAINING
        });
        if (session has :createField) {
            _fExercise = session.createField("Uebung", 0, FitContributor.DATA_TYPE_STRING,
                {:mesgType => FitContributor.MESG_TYPE_LAP, :count => 32});
            _fReps = session.createField("Wiederholungen", 1, FitContributor.DATA_TYPE_UINT16,
                {:mesgType => FitContributor.MESG_TYPE_LAP, :units => "Wdh."});
            _fWeight = session.createField("Gewicht", 2, FitContributor.DATA_TYPE_FLOAT,
                {:mesgType => FitContributor.MESG_TYPE_LAP, :units => "kg"});
            _fExercise.setData("Pause");
            _fReps.setData(0);
            _fWeight.setData(0.0);
        }
        session.start();
        _recStart = now();
        note("recStart");
    }

    function endRecording(save as Boolean) as Void {
        if (session == null) {
            return;
        }
        note(save ? "recSave" : "recDiscard");
        if (save) {
            sendHeartRate();
        }
        if (session.isRecording()) {
            session.stop();
        }
        // Unter 1 Minute: versehentlich gestartet, nicht in Garmin Connect.
        if (save && now() - _recStart >= 60) {
            session.save();
        } else {
            session.discard();
        }
        session = null;
    }

    function heartRate() as Number? {
        var info = Activity.getActivityInfo();
        return info != null ? info.currentHeartRate : null;
    }

    // ------------------------------------------------------------ Testbuild

    // Nur im Testbuild (ohne -r): Beispieldaten für den Simulator.
    (:debug)
    function demo() as Void {
        demoMode = true;
        var t = now();
        var mode = DEMO_MODE;
        var set = {"ex" => "Kniebeuge", "no" => 1, "reps" => 8, "w" => 85.0, "step" => 2.5, "bw" => false, "rest" => 90,
            "doneCount" => 0, "machine" => "12", "nextReps" => 8};
        if (mode.equals("idle") || mode.equals("idle2")) {
            state = {"idle" => true, "day" => "Satzweise", "place" => "studio",
                "days" => [{"id" => "limbs", "label" => "Limbs · dran", "p" => true}, {"id" => "torso", "label" => "Torso"},
                    {"id" => "gk", "label" => "Ganzkörper"}]};
            if (mode.equals("idle2")) {
                pickedPlace = "studio";
            }
            return;
        }
        if (mode.equals("next") || mode.equals("feedback")) {
            state = {"idle" => false, "phase" => mode, "day" => "Limbs · Studio", "startS" => t - 60,
                "title" => mode.equals("next") ? "Womit startest du?" : "Kniebeuge: Wie war's?",
                "text" => "",
                "rows" => mode.equals("next")
                    ? [[{"id" => "pick:Kniebeuge", "label" => "Kniebeuge", "p" => true}, {"id" => "pick:Rumänisches Kreuzheben", "label" => "Rumän. Kreuzheben"}],
                        [{"id" => "pick:Beinpresse", "label" => "Beinpresse"}, {"id" => "undo", "label" => "Zurück"}]]
                    : [[{"id" => "rate:leicht", "label" => "Leicht"}, {"id" => "rate:passend", "label" => "Passend", "p" => true}, {"id" => "rate:schwer", "label" => "Schwer"}]],
                "wide" => mode.equals("next") ? {"id" => "cancel", "label" => "Training beenden"} : null};
            return;
        }
        if (mode.equals("log") || mode.equals("rest")) {
            set["doneCount"] = 1;
        }
        if (mode.equals("rest")) {
            set["no"] = 2;
        }
        state = {"idle" => false, "phase" => mode, "day" => "Limbs · Studio", "startS" => t - 242,
            "warmupS" => t - 134, "setStartS" => t - 42, "restStartS" => t - 6, "restEndS" => t + 84,
            "sound" => false, "rows" => [], "wide" => null, "set" => set};
    }

    (:release)
    function demo() as Void {
    }
}

class HelloListener extends Communications.ConnectionListener {
    private var _app as SatzweiseApp;

    function initialize(app as SatzweiseApp) {
        ConnectionListener.initialize();
        _app = app;
    }

    function onComplete() as Void {
        _app.connected = true;
    }

    function onError() as Void {
        _app.connected = false;
    }
}

class SendListener extends Communications.ConnectionListener {
    private var _app as SatzweiseApp;
    private var _gen as Number;

    function initialize(app as SatzweiseApp, gen as Number) {
        ConnectionListener.initialize();
        _app = app;
        _gen = gen;
    }

    function onComplete() as Void {
        _app.sentBy(_gen, true);
    }

    function onError() as Void {
        _app.sentBy(_gen, false);
    }
}

function getApp() as SatzweiseApp {
    return Application.getApp() as SatzweiseApp;
}
