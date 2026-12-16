import 'dart:async';
import 'dart:convert';

import 'store.dart';

class AgentEvent {
  AgentEvent.fromRow(Data row)
    : id = row['id'] as String,
      type = row['event_type'] as String,
      rootTaskId = row['root_task_id'] as String,
      taskId = row['task_id'] as String,
      agentId = row['agent_id'] as String,
      sequence = row['sequence'] as int,
      timestamp = DateTime.parse(row['created_at'] as String),
      payload = jsonDecode(row['payload'] as String) as Data;
  final String id, type, rootTaskId, taskId, agentId;
  final int sequence;
  final DateTime timestamp;
  final Data payload;
  String? get parentAgentId => payload['parent_agent_id'] as String?;
}

typedef _Progress = ({String agent, Data payload});

/// Lifecycle events are committed by the state transaction. Only disposable
/// progress samples use this batch path.
class EventBus {
  EventBus(this.store, {required this.onError});
  final SubAgentStore store;
  final void Function(Object, StackTrace) onError;
  final _pending = <_Progress>[];
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool _closed = false;

  void progress(String agent, Data payload) {
    if (_closed) throw StateError('Event bus closed');
    _pending.add((agent: agent, payload: Map.of(payload)));
    if (_pending.length >= 20) {
      unawaited(flush());
    } else {
      _timer ??= Timer(const Duration(milliseconds: 300), flush);
    }
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    if (_pending.isEmpty) return _tail;
    final batch = List<_Progress>.of(_pending);
    _pending.clear();
    _tail = _tail.then((_) => _commit(store, batch)).catchError(onError);
    return _tail;
  }

  static Future<void> _commit(SubAgentStore store, List<_Progress> batch) =>
      store.transaction((r) {
        for (final item in batch) {
          r.event(item.agent, 'AGENT_PROGRESS', item.payload);
        }
      });

  /// Replay from a persisted cursor so a detached Flutter engine can catch up.
  Stream<AgentEvent> watchTaskTree(String rootTaskId, {int after = 0}) async* {
    var cursor = after;
    while (!_closed) {
      final events = await _read(store, rootTaskId, cursor);
      for (final event in events) {
        if (_closed) return;
        if (event.sequence <= cursor) continue;
        cursor = event.sequence;
        yield event;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  static Future<List<AgentEvent>> _read(
    SubAgentStore db,
    String tree,
    int after,
  ) => db.transaction(
    (r) => r.events(tree, after: after).map(AgentEvent.fromRow).toList(),
  );
  Future<void> close() {
    _closed = true;
    return flush();
  }
}
