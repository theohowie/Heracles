import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:dart_agent_core/dart_agent_core.dart';
import 'package:dio/dio.dart';
import 'package:heracles_backend/src/sub_agent/resources.dart';
import 'package:heracles_backend/src/sub_agent/store.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

Future<void> _increment(String dir, String path, bool model) =>
    Isolate.run(() async {
      final store = SubAgentStore(dir);
      Future<void> increment() async {
        final file = File(path);
        final value = int.parse(await file.readAsString());
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await file.writeAsString('${value + 1}', flush: true);
      }

      if (model) {
        await ProviderRateLimiter(
          parallel: 1,
        ).run('shared-provider', 50, increment, store: store);
      } else {
        await ResourceLockManager().protect(
          LockLevel.pathExclusive,
          increment,
          path: path,
          store: store,
        );
      }
    });

Future<String> _seed(SubAgentStore store) => store.transaction(
  (r) => r.createRoot(
    session: 'chat',
    objective: 'keep',
    provider: 'model',
    model: 'm',
    allowedTools: [],
  ),
);

T _db<T>(String path, T Function(Database) run) {
  final db = sqlite3.open(path);
  try {
    return run(db);
  } finally {
    db.close();
  }
}

void main() {
  late Directory dir;
  late SubAgentStore store;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hsr-shared-');
    store = SubAgentStore(dir.path);
  });
  tearDown(() => dir.delete(recursive: true));

  test('two engines upgrade V1 once and preserve existing tasks', () async {
    final id = await _seed(store);
    _db(
      store.path,
      (db) => db.execute(
        'DROP TABLE runtime_tickets; DROP TABLE provider_buckets; PRAGMA user_version=1;',
      ),
    );
    final rows = await Future.wait([
      store.getAgent(id),
      SubAgentStore(dir.path).getAgent(id),
    ]);
    expect(rows.map((a) => a['objective']), ['keep', 'keep']);
    _db(store.path, (db) {
      expect(db.userVersion, 2);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    });
  });

  for (final model in [false, true]) {
    test(
      'separate isolates coordinate ${model ? "provider slots" : "path writes"}',
      () async {
        await _seed(store);
        final file = File('${dir.path}/counter');
        await file.writeAsString('0');
        await Future.wait(
          List.generate(5, (_) => _increment(dir.path, file.path, model)),
        );
        expect(await file.readAsString(), '5');
        _db(
          store.path,
          (db) => expect(db.select('SELECT * FROM runtime_tickets'), isEmpty),
        );
      },
    );
  }

  test('device waiters retain priority and FIFO, dead owner expires', () async {
    Future<bool> take(String id, int priority) =>
        store.tryAcquireTicket(id, 'device', priority: priority);
    expect(await take('active', 0), isTrue);
    expect(await take('first', 1), isFalse);
    expect(await take('second', 1), isFalse);
    expect(await take('urgent', 5), isFalse);
    final watcher = sqlite3.open(store.path);
    try {
      Object? version() =>
          watcher.select('PRAGMA data_version').single.values.first;
      final before = version();
      expect(await take('urgent', 5), isFalse);
      expect(
        version(),
        before,
        reason: 'polling must not refresh the task dashboard',
      );
      watcher.execute(
        "UPDATE runtime_tickets SET expires_ms=expires_ms-30000 WHERE ticket='urgent'",
      );
      expect(await take('urgent', 5), isFalse);
      expect(
        version(),
        isNot(before),
        reason: 'a long wait must refresh its ticket',
      );
    } finally {
      watcher.close();
    }
    _db(
      store.path,
      (db) => db.execute(
        "UPDATE runtime_tickets SET expires_ms=0 WHERE ticket='active'",
      ),
    );
    expect(await take('first', 1), isFalse);
    expect(await take('urgent', 5), isTrue);
    expect(await store.renewTicket('active'), isFalse);
    await store.releaseTicket('urgent');
    expect(await take('second', 1), isFalse);
    expect(await take('first', 1), isTrue);
    await store.releaseTicket('first');
    expect(await take('second', 1), isTrue);
  });

  test(
    'cancelled device waiter exits and expired atomic write drains before next owner',
    () async {
      final drain = Completer<void>(), expired = Completer<void>();
      final first = ResourceLockManager().protect(
        LockLevel.deviceExclusive,
        () => drain.future,
        store: store,
        lease: const Duration(milliseconds: 20),
        onExpiry: expired.complete,
      );
      await expired.future;
      final token = CancelToken();
      final waiter = ResourceLockManager().protect(
        LockLevel.deviceExclusive,
        () async => fail('overlap'),
        store: store,
        cancel: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      token.cancel();
      await expectLater(waiter, throwsA(isA<DioException>()));
      drain.complete();
      await first;
      expect(
        await ResourceLockManager().protect(
          LockLevel.deviceExclusive,
          () async => 42,
          store: store,
        ),
        42,
      );
      _db(
        store.path,
        (db) => expect(db.select('SELECT * FROM runtime_tickets'), isEmpty),
      );
    },
  );

  test(
    'shared provider reconciles actual usage and enforces RPM and TPM independently',
    () async {
      final limiter = ProviderRateLimiter(rpm: 2, tpm: 100);
      await limiter.run(
        'shared-provider',
        100,
        () async => ModelMessage(
          model: 'm',
          textOutput: 'ok',
          usage: ModelUsage(
            promptTokens: 10,
            completionTokens: 5,
            totalTokens: 15,
          ),
        ),
        store: store,
      );
      final other = SubAgentStore(dir.path);
      await ProviderRateLimiter(rpm: 2, tpm: 100)
          .run('shared-provider', 60, () async => 1, store: other)
          .timeout(const Duration(seconds: 3));
      _db(store.path, (db) {
        final row = db.select('SELECT * FROM provider_buckets').single;
        expect(row['requests'], lessThan(1));
        expect(row['tokens'], inInclusiveRange(25, 35));
        expect(row['resource'], isNot(contains('shared-provider')));
      });
      expect(
        await store.tryAcquireTicket(
          'a',
          'quota',
          priority: 0,
          rpm: 2,
          tpm: 100,
          reserve: 90,
        ),
        isTrue,
      );
      await store.releaseTicket('a');
      expect(
        await other.tryAcquireTicket(
          'b',
          'quota',
          priority: 0,
          rpm: 2,
          tpm: 100,
          reserve: 50,
        ),
        isFalse,
      );
      await other.releaseTicket('b');
      expect(
        await other.tryAcquireTicket(
          'c',
          'quota',
          priority: 0,
          rpm: 2,
          tpm: 100,
          reserve: 1,
        ),
        isTrue,
      );
      await other.releaseTicket('c');
      expect(
        await store.tryAcquireTicket(
          'd',
          'quota',
          priority: 0,
          rpm: 2,
          tpm: 100,
          reserve: 1,
        ),
        isFalse,
      );
      expect(
        await store.tryAcquireTicket(
          'e',
          'different',
          priority: 0,
          rpm: 2,
          tpm: 100,
          reserve: 1,
        ),
        isTrue,
      );
    },
  );
}
