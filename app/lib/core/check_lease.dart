import 'dart:async';

import 'package:storize_domain/storize_domain.dart';

/// Keeps two checks of the same account from running at once: a foreground
/// "Check now" and a background check task (T-061).
///
/// It is a lease in the shared `governor_lease` table under [key], so it works
/// across isolates. Inside one isolate it counts holders, so the stories and
/// posts tasks of the same isolate can overlap without one release freeing the
/// lease under the other.
final class CheckLease {
  /// Creates the lease for `holder`: one fixed name per kind of isolate
  /// (foreground or background), so a restarted task takes its own stale lease
  /// back at once.
  CheckLease({
    required this._leases,
    required this._clock,
    required this._holder,
    Future<void> Function(Duration)? delay,
  }) : _delay = delay ?? Future<void>.delayed;

  /// The lease table key (the other keys are -1 login, -2 downloads, -3 move).
  static const int key = -4;

  /// The lease lasts this long and is renewed while held, so a task the
  /// system killed (no release) frees it within about two minutes.
  static const Duration ttl = Duration(minutes: 2);

  /// How often a held lease is renewed.
  static const Duration renewEvery = Duration(seconds: 30);

  /// How often a waiting caller tries again.
  static const Duration poll = Duration(milliseconds: 500);

  final GovernorLeaseRepo _leases;
  final Clock _clock;
  final String _holder;
  final Future<void> Function(Duration) _delay;

  int _depth = 0;
  Timer? _renew;

  /// Takes the lease, trying again every [poll] for up to [wait]. Returns
  /// false when another holder still has it.
  Future<bool> acquire({Duration wait = Duration.zero}) async {
    if (_depth > 0) {
      _depth++;
      return true;
    }
    final started = _clock.now();
    while (true) {
      final lease = await _leases.acquire(
        accountId: key,
        holder: _holder,
        ttl: ttl,
        initialBucket: GovernorBucket(tokens: 0, lastRefillAt: _clock.now()),
      );
      if (lease != null) {
        _depth = 1;
        _renew = Timer.periodic(renewEvery, (_) {
          unawaited(
            _leases
                .renew(accountId: key, holder: _holder, ttl: ttl)
                .catchError((Object _) => false),
          );
        });
        return true;
      }
      if (_clock.now().difference(started) >= wait) return false;
      await _delay(poll);
    }
  }

  /// Gives the lease back (when the last holder in this isolate is done).
  Future<void> release() async {
    if (_depth == 0) return;
    if (--_depth > 0) return;
    _renew?.cancel();
    _renew = null;
    try {
      await _leases.release(accountId: key, holder: _holder);
    } on Object {
      // The ttl frees it.
    }
  }
}
