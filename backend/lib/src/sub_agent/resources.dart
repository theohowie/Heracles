import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dart_agent_core/dart_agent_core.dart'
    show TransientModelError, ModelMessage;
import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import 'store.dart';

enum LockLevel { none, pathExclusive, deviceExclusive }

Future<T> _shared<T>(
  SubAgentStore store,
  String key,
  Future<T> Function() action, {
  required CancelToken? cancel,
  int priority = 0,
  int parallel = 1,
  int rpm = 0,
  int tpm = 0,
  int reserve = 0,
  Duration? lease,
  void Function()? onExpiry,
}) async {
  final ticket = const Uuid().v4();
  final resource = sha256.convert(utf8.encode(key)).toString();
  Timer? heartbeat, expiry;
  var refund = 0;
  var finished = false;
  var renewing = false;
  try {
    var waitMs = 100;
    while (true) {
      cancel?.throwIfStopped();
      if (await store.tryAcquireTicket(
        ticket,
        resource,
        priority: priority,
        parallel: parallel,
        rpm: rpm,
        tpm: tpm,
        reserve: reserve,
      )) {
        break;
      }
      // Keep cancellation subscriptions bounded even for a long quota wait.
      await Future<void>.delayed(Duration(milliseconds: waitMs));
      if (rpm > 0) waitMs = min(500, waitMs + 50);
    }
    cancel?.throwIfStopped();
    heartbeat = Timer.periodic(const Duration(seconds: 25), (_) async {
      if (renewing) return;
      renewing = true;
      try {
        if (!await store.renewTicket(ticket) && !finished) {
          cancel?.cancel('resource lease lost');
        }
      } catch (e) {
        if (!finished) cancel?.cancel(e);
      } finally {
        renewing = false;
      }
    });
    // A timed-out atomic write retains its slot until the actual return.
    if (lease != null && onExpiry != null) expiry = Timer(lease, onExpiry);
    final result = await action();
    if (rpm > 0 && result is ModelMessage && result.usage != null) {
      final usage = result.usage!;
      final used = max(
        usage.totalTokens,
        usage.promptTokens + usage.completionTokens,
      );
      if (used > 0) refund = reserve - used;
    }
    return result;
  } finally {
    finished = true;
    heartbeat?.cancel();
    expiry?.cancel();
    await store.releaseTicket(ticket, refund: refund, tpm: tpm);
  }
}

class _Ticket {
  _Ticket(this.priority);
  final int priority;
  final ready = Completer<void>();
}

class ResourceLockManager {
  // Approval conflict tracking and the lock must agree on path aliases.
  static String _pathKey(String path) {
    final normalized = p.normalize(p.absolute(path));
    return Platform.isAndroid || Platform.isWindows
        ? normalized.toLowerCase()
        : normalized;
  }

  static String pathDigest(String path) =>
      sha256.convert(utf8.encode('tool:${_pathKey(path)}')).toString();

  final _queues = <String, List<_Ticket>>{};
  Future<T> protect<T>(
    LockLevel level,
    Future<T> Function() action, {
    SubAgentStore? store,
    String? path,
    int priority = 0,
    Duration lease = const Duration(seconds: 60),
    CancelToken? cancel,
    void Function()? onExpiry,
  }) async {
    cancel?.throwIfStopped();
    if (level == LockLevel.none) return action();
    if (level == LockLevel.pathExclusive &&
        (path == null || path.trim().isEmpty)) {
      throw ArgumentError('path required');
    }
    final key = level == LockLevel.deviceExclusive ? 'device' : _pathKey(path!);
    if (store != null) {
      return _shared(
        store,
        'tool:$key',
        action,
        cancel: cancel,
        priority: priority,
        lease: lease,
        onExpiry: onExpiry,
      );
    }
    final queue = _queues.putIfAbsent(key, () => []);
    final ticket = _Ticket(priority);
    if (queue.isEmpty) {
      queue.add(ticket);
      ticket.ready.complete();
    } else {
      final i = queue.indexWhere((t) => t.priority < priority, 1);
      queue.insert(i < 0 ? queue.length : i, ticket);
    }
    Timer? timer;
    try {
      await Future.any([
        ticket.ready.future,
        if (cancel != null) cancel.whenCancel.then<void>((e) => throw e),
      ]);
      cancel?.throwIfStopped();
      // A timed-out atomic write retains ownership until it actually stops.
      timer = Timer(lease, () {
        onExpiry?.call();
      });
      return await action();
    } finally {
      timer?.cancel();
      queue.remove(ticket);
      if (queue.isEmpty) {
        _queues.remove(key);
      } else if (!queue.first.ready.isCompleted) {
        queue.first.ready.complete();
      }
    }
  }
}

extension on CancelToken {
  void throwIfStopped() {
    if (isCancelled) throw cancelError!;
  }
}

class ProviderRateLimiter {
  ProviderRateLimiter({
    this.parallel = 2,
    this.rpm = 60,
    this.tpm = 120000,
    Future<void> Function(Duration)? sleep,
  }) : sleep = sleep ?? Future<void>.delayed {
    if (parallel < 1 || rpm < 1 || tpm < 1) {
      throw ArgumentError('Invalid provider limits');
    }
  }
  final int parallel, rpm, tpm;
  final Future<void> Function(Duration) sleep;
  final _locks = ResourceLockManager();
  final _buckets = <String, _Bucket>{};
  final _random = Random();

  Future<T> run<T>(
    String provider,
    int tokens,
    Future<T> Function() request, {
    SubAgentStore? store,
    CancelToken? cancel,
  }) async {
    if (tokens < 0 || tokens > tpm) throw StateError('BUDGET_EXCEEDED');
    for (var attempt = 0; ; attempt++) {
      cancel?.throwIfStopped();
      try {
        if (store != null) {
          return await _shared(
            store,
            'model:$provider',
            request,
            cancel: cancel,
            parallel: parallel,
            rpm: rpm,
            tpm: tpm,
            reserve: tokens,
          );
        }
        final bucket = _buckets.putIfAbsent(
          provider,
          () => _Bucket(rpm.toDouble(), tpm.toDouble()),
        );
        // Choose the least occupied lane, retaining FIFO order within it.
        final lanes = bucket.lanes ??= List.filled(parallel, 0);
        final lane = lanes.indexOf(lanes.reduce(min));
        lanes[lane]++;
        try {
          return await _locks.protect(
            LockLevel.pathExclusive,
            () async {
              while (true) {
                cancel?.throwIfStopped();
                final elapsed = bucket.clock.elapsedMicroseconds / 60000000;
                bucket.clock.reset();
                bucket.requests = min(
                  rpm.toDouble(),
                  bucket.requests + elapsed * rpm,
                );
                bucket.tokens = min(
                  tpm.toDouble(),
                  bucket.tokens + elapsed * tpm,
                );
                final wait = max(
                  (1 - bucket.requests) / rpm,
                  (tokens - bucket.tokens) / tpm,
                );
                if (wait <= 0) break;
                await _delay(
                  Duration(microseconds: (wait * 60000000).ceil()),
                  cancel,
                );
              }
              bucket.requests--;
              bucket.tokens -= tokens;
              final result = await request();
              // Reserve the requested window while in flight, then reconcile
              // using provider usage. Without usage retain the reservation.
              if (result is ModelMessage && result.usage != null) {
                final usage = result.usage!;
                final used = max(
                  usage.totalTokens,
                  usage.promptTokens + usage.completionTokens,
                );
                if (used > 0) {
                  bucket.tokens = min(
                    tpm.toDouble(),
                    bucket.tokens + tokens - used,
                  );
                }
              }
              return result;
            },
            path: 'provider-${Uri.encodeComponent(provider)}-$lane',
            cancel: cancel,
          );
        } finally {
          lanes[lane]--;
        }
      } catch (e) {
        final (status, header) = switch (e) {
          TransientModelError() => (e.status, e.retryAfter),
          DioException() => (
            e.response?.statusCode ?? 0,
            e.response?.headers['retry-after']?.firstOrNull,
          ),
          _ => (0, null),
        };
        if (attempt >= 3 ||
            (status != 429 && (status < 500 || status >= 600))) {
          rethrow;
        }
        Duration? retry;
        if (header != null) {
          final seconds = int.tryParse(header);
          if (seconds != null) {
            retry = Duration(seconds: seconds);
          } else {
            try {
              retry = HttpDate.parse(header).difference(DateTime.now());
            } on FormatException {
              /* fall back */
            } on HttpException {
              /* invalid date */
            }
          }
        }
        await _delay(
          retry != null && !retry.isNegative
              ? retry
              : Duration(
                  milliseconds: 1000 * (1 << attempt) + _random.nextInt(251),
                ),
          cancel,
        );
      }
    }
  }

  Future<void> _delay(Duration d, CancelToken? cancel) => Future.any([
    sleep(d),
    if (cancel != null) cancel.whenCancel.then<void>((e) => throw e),
  ]);
}

class _Bucket {
  _Bucket(this.requests, this.tokens);
  double requests, tokens;
  List<int>? lanes;
  final clock = Stopwatch()..start();
}
