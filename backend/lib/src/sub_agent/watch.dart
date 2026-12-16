part of 'store.dart';

/// Keep one reader for the lifetime of the chat subscription. SQLite's
/// data_version also observes commits made by the other Flutter engine.
extension DashboardSubscription on SubAgentStore {
  Stream<Data> watchDashboard(String session, {String? workspace}) {
    final port = ReceivePort();
    final stopped = Completer<void>();
    SendPort? stop;
    var cancelled = false;
    late final StreamController<Data> out;
    out = StreamController<Data>(
      onListen: () async {
        port.listen((message) {
          if (message is SendPort) {
            stop = message;
            if (cancelled) stop!.send(null);
          } else if (message == null) {
            port.close();
            if (!stopped.isCompleted) stopped.complete();
            if (!cancelled) unawaited(out.close());
          } else if (!cancelled) {
            if (message is Data) {
              out.add(message);
            } else {
              out.addError(StateError(message.toString()));
            }
          }
        });
        try {
          await Isolate.spawn(
            _watch,
            (path, session, workspace, port.sendPort),
            onExit: port.sendPort,
            onError: port.sendPort,
          );
        } catch (e, st) {
          if (!cancelled) out.addError(e, st);
          port.close();
          stopped.complete();
          unawaited(out.close());
        }
      },
      onCancel: () {
        cancelled = true;
        stop?.send(null);
        return stopped.future;
      },
    );
    return out.stream;
  }
}

Future<void> _watch((String, String, String?, SendPort) options) async {
  final (path, session, workspace, port) = options;
  final stop = ReceivePort();
  port.send(stop.sendPort);
  final finished = Completer<void>();
  stop.listen((_) {
    if (!finished.isCompleted) finished.complete();
  });
  Database? reader;
  Timer? timer;
  try {
    SubAgentStore._transaction(path, (r) => r.interruptExpired(DateTime.now()));
    final db = reader = sqlite3.open(path);
    db.execute(databasePragmas);
    final repository = AgentRepository._(db);
    int? version;
    DateTime? expires;
    void tick() {
      try {
        final current =
            db.select('PRAGMA data_version').single.values.first as int;
        final now = DateTime.now().toUtc();
        if (expires != null && expires!.isBefore(now)) {
          SubAgentStore._transaction(path, (r) => r.interruptExpired(now));
        } else if (current == version) {
          return;
        }
        db.execute('BEGIN');
        late Data frame;
        try {
          frame = SubAgentStore._dashboard(repository, session, workspace);
          db.execute('COMMIT');
        } catch (_) {
          db.execute('ROLLBACK');
          rethrow;
        }
        version = current;
        expires = null;
        for (final a in frame['agents'] as List<Data>) {
          final expiry = DateTime.tryParse(
            a['lease_expires_at'] as String? ?? '',
          );
          if (expiry != null &&
              (expires == null || expiry.isBefore(expires!))) {
            expires = expiry;
          }
        }
        port.send(frame);
      } catch (e, st) {
        if (!finished.isCompleted) finished.completeError(e, st);
      }
    }

    tick();
    timer = Timer.periodic(const Duration(milliseconds: 100), (_) => tick());
    await finished.future;
  } finally {
    timer?.cancel();
    stop.close();
    reader?.close();
  }
}
