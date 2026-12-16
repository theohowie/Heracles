enum AgentStatus {
  created,
  queued,
  running,
  waitingInput,
  waitingApproval,
  paused,
  interrupted,
  completed,
  failed,
  cancelled;

  String get sql => switch (this) {
    waitingInput => 'WAITING_INPUT',
    waitingApproval => 'WAITING_APPROVAL',
    _ => name.toUpperCase(),
  };
  static AgentStatus parse(String value) =>
      values.singleWhere((s) => s.sql == value);
  bool get active =>
      const {queued, running, waitingInput, waitingApproval}.contains(this);
  bool get terminal => const {completed, failed, cancelled}.contains(this);
}

class AgentManager {
  static bool allows(
    AgentStatus from,
    AgentStatus to, {
    bool explicitRetry = false,
  }) {
    switch (from) {
      case AgentStatus.created:
        return to == AgentStatus.queued || to == AgentStatus.cancelled;
      case AgentStatus.queued:
        return const {
          AgentStatus.running,
          AgentStatus.paused,
          AgentStatus.cancelled,
          AgentStatus.interrupted,
        }.contains(to);
      case AgentStatus.running:
        return to.terminal ||
            const {
              AgentStatus.waitingInput,
              AgentStatus.waitingApproval,
              AgentStatus.paused,
              AgentStatus.interrupted,
            }.contains(to);
      case AgentStatus.waitingInput:
      case AgentStatus.waitingApproval:
        return const {
          AgentStatus.running,
          AgentStatus.paused,
          AgentStatus.failed,
          AgentStatus.cancelled,
          AgentStatus.interrupted,
        }.contains(to);
      case AgentStatus.paused:
      case AgentStatus.interrupted:
        return to == AgentStatus.queued ||
            to == AgentStatus.cancelled ||
            (from == AgentStatus.interrupted && to == AgentStatus.failed);
      case AgentStatus.failed:
        return explicitRetry && to == AgentStatus.queued;
      case AgentStatus.completed:
      case AgentStatus.cancelled:
        return false;
    }
  }
}
