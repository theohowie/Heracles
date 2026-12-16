import 'dart:convert';
import 'dart:io';

import 'package:heracles_backend/sub_agent.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<void> _expire(SubAgentStore store) => store.transaction((r) {
  r.interruptExpired(DateTime.now().add(const Duration(minutes: 3)));
});

Future<List<Data>> _uncertain(SubAgentStore store, String id) =>
    store.transaction((r) => r.uncertainWrites(id));

void main() {
  test(
    'TC-038 real worker death between disk write and journal commit',
    () async {
      final dir = await Directory.systemTemp.createTemp('hsr-crash');
      addTearDown(() async => dir.delete(recursive: true));
      final worker = await Process.run(Platform.resolvedExecutable, [
        'run',
        'test/fixtures/hsr/crash_worker.dart',
        dir.path,
      ]);
      final mark = File(p.join(dir.path, 'checkpoint.json'));
      expect(mark.existsSync(), isTrue, reason: worker.stderr.toString());
      expect(worker.exitCode, isNot(0));
      final ids = (jsonDecode(await mark.readAsString()) as List)
          .cast<String>();
      final root = ids.first, child = ids.last;
      final store = SubAgentStore(dir.path);
      final file = File(p.join(dir.path, 'output.txt'));
      expect(await file.readAsString(), 'once');
      expect((await _uncertain(store, child)).single['status'], 'RUNNING');
      await _expire(store);
      expect((await store.getAgent(child))['status'], 'INTERRUPTED');
      Future<void> recover(bool confirmed) => store.recover(
        root,
        child,
        'chat',
        dir.path,
        'provider',
        'm',
        confirmed,
      );
      await expectLater(
        recover(false),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'CONFIRM_WRITE_REQUIRED',
          ),
        ),
      );
      expect((await store.getAgent(child))['status'], 'INTERRUPTED');
      await recover(true);
      expect((await store.getAgent(child))['status'], 'QUEUED');
      expect(await _uncertain(store, child), isEmpty);
      final journal = (await store.details(child))['工具'] as List;
      expect(journal.single['status'], 'REJECTED');
      await expectLater(recover(true), throwsStateError);
      expect(await file.readAsString(), 'once');
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
