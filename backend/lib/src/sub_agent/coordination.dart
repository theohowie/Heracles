part of 'store.dart';

// Never keep a SQLite transaction open during a tool or network call.
// Only random ticket IDs and hashed resource identities are persisted.
extension RuntimeCoordination on SubAgentStore {
  static const _ttlMs = 120000;

  Future<bool> tryAcquireTicket(
    String ticket,
    String resource, {
    required int priority,
    int parallel = 1,
    int rpm = 0,
    int tpm = 0,
    int reserve = 0,
  }) => transaction((r) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final db = r._db;
    db.execute('DELETE FROM runtime_tickets WHERE expires_ms<=?', [now]);
    // Polling a blocked ticket must not generate a WAL commit and a dashboard
    // refresh on every poll. Refresh only after 25s, like a running owner.
    db.execute(
      '''INSERT INTO runtime_tickets(ticket,resource,priority,expires_ms)
      VALUES(?,?,?,?) ON CONFLICT(ticket) DO UPDATE SET expires_ms=excluded.expires_ms
      WHERE runtime_tickets.expires_ms <= excluded.expires_ms - 25000''',
      [ticket, resource, priority, now + _ttlMs],
    );
    final active =
        db
                .select(
                  'SELECT COUNT(*) FROM runtime_tickets WHERE resource=? AND granted=1',
                  [resource],
                )
                .single
                .values
                .first
            as int;
    if (active >= parallel) return false;
    final next = db
        .select(
          '''SELECT ticket FROM runtime_tickets
      WHERE resource=? AND granted=0 ORDER BY priority DESC,rowid LIMIT 1''',
          [resource],
        )
        .firstOrNull;
    if (next?['ticket'] != ticket) return false;
    if (rpm > 0) {
      final row = db.select('SELECT * FROM provider_buckets WHERE resource=?', [
        resource,
      ]).firstOrNull;
      final elapsed = row == null
          ? 0.0
          : ((now - (row['updated_ms'] as int)) / 60000).clamp(
              0.0,
              double.infinity,
            );
      final requests = row == null
          ? rpm.toDouble()
          : ((row['requests'] as double) + elapsed * rpm).clamp(
              0.0,
              rpm.toDouble(),
            );
      final tokens = row == null
          ? tpm.toDouble()
          : ((row['tokens'] as double) + elapsed * tpm).clamp(
              double.negativeInfinity,
              tpm.toDouble(),
            );
      if (requests < 1 || tokens < reserve) return false;
      db.execute('INSERT OR REPLACE INTO provider_buckets VALUES(?,?,?,?)', [
        resource,
        requests - 1,
        tokens - reserve,
        now,
      ]);
    }
    db.execute('UPDATE runtime_tickets SET granted=1 WHERE ticket=?', [ticket]);
    return true;
  });

  Future<bool> renewTicket(String ticket) => transaction((r) {
    r._db.execute(
      'UPDATE runtime_tickets SET expires_ms=? WHERE ticket=? AND granted=1',
      [DateTime.now().millisecondsSinceEpoch + _ttlMs, ticket],
    );
    return r._db.updatedRows == 1;
  });

  Future<void> releaseTicket(String ticket, {int refund = 0, int tpm = 0}) =>
      transaction((r) {
        if (refund != 0) {
          r._db.execute(
            '''UPDATE provider_buckets SET tokens=MIN(?,tokens+?)
        WHERE resource=(SELECT resource FROM runtime_tickets WHERE ticket=? AND granted=1)''',
            [tpm, refund, ticket],
          );
        }
        r._db.execute('DELETE FROM runtime_tickets WHERE ticket=?', [ticket]);
      });
}
