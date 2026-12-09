import 'package:heracles_backend/heracles_backend.dart';
import 'package:test/test.dart';

void main() {
  test('researcher read-only tool allowlist blocks mutating tools', () {
    expect(isReadOnlyToolName('read_file'), isTrue);
    expect(isReadOnlyToolName('grep'), isTrue);
    expect(isReadOnlyToolName('list_dir'), isTrue);
    expect(isReadOnlyToolName('write_file'), isFalse);
    expect(isReadOnlyToolName('edit_file'), isFalse);
    expect(isReadOnlyToolName('run_command'), isFalse);
    expect(isReadOnlyToolName('apply_file_ops'), isFalse);
  });

  test('SubAgentScheduler.scopesOverlap detects nested, identical, and undeclared paths', () {
    expect(SubAgentScheduler.scopesOverlap(['lib/a.dart'], ['lib/b.dart']), isFalse);
    expect(SubAgentScheduler.scopesOverlap(['lib/a'], ['lib/a/x.dart']), isTrue);
    expect(SubAgentScheduler.scopesOverlap(['./lib/a/'], ['lib/a']), isTrue);
    // 未声明范围保守视为重叠
    expect(SubAgentScheduler.scopesOverlap([], ['lib/a.dart']), isTrue);
  });

  test('SubAgentScheduler.planWaves parallelizes researchers and serializes conflicting coders', () {
    final waves = SubAgentScheduler.planWaves(const [
      SubAgentTaskSpec(
        role: SubAgentRole.researcher,
        title: '扫模块 A',
        prompt: 'read A',
      ),
      SubAgentTaskSpec(
        role: SubAgentRole.coder,
        title: '改 lib/a',
        prompt: 'edit lib/a',
        scopePaths: ['lib/a'],
      ),
      SubAgentTaskSpec(
        role: SubAgentRole.coder,
        title: '改 lib/b',
        prompt: 'edit lib/b',
        scopePaths: ['lib/b'],
      ),
      SubAgentTaskSpec(
        role: SubAgentRole.coder,
        title: '改 lib/a/sub.dart',
        prompt: 'edit lib/a/sub.dart',
        scopePaths: ['lib/a/sub.dart'],
      ),
    ]);

    // 波次 1：researcher + lib/a coder + lib/b coder（互不冲突并发）
    // 波次 2：lib/a/sub.dart coder（与 lib/a 冲突，自动串行到下一波）
    expect(waves.length, 2);
    expect(waves[0].length, 3);
    expect(waves[1].length, 1);
    expect(waves[1].single.title, '改 lib/a/sub.dart');
  });

  test('SubAgentScheduler.planWaves enforces ContractAgent.maxParallelSubAgents cap', () {
    final tasks = List<SubAgentTaskSpec>.generate(
      8,
      (i) => SubAgentTaskSpec(
        role: SubAgentRole.researcher,
        title: 'R$i',
        prompt: 'p$i',
      ),
    );
    final waves = SubAgentScheduler.planWaves(tasks);
    final total = waves.fold<int>(0, (acc, w) => acc + w.length);
    expect(total, ContractAgent.maxParallelSubAgents);
  });
}
