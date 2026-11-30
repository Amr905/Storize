// T-071 QA-1: a call for another login must never close a session while a
// call on the current login is still running.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/composition_platform.dart';

void main() {
  test('a switch waits for running calls, then closes the old login', () async {
    final log = <String>[];
    final gate = LoginSwitchGate((id) async => log.add('close:$id'));
    final slowB = Completer<void>();

    final b = gate.run(2, () async {
      log.add('B start');
      await slowB.future;
      log.add('B end');
    });
    await Future<void>.delayed(Duration.zero);
    final a = gate.run(1, () async => log.add('A'));
    await Future<void>.delayed(Duration.zero);
    expect(log, ['B start'], reason: 'A must not start or close B mid-call');

    slowB.complete();
    await Future.wait([a, b]);
    expect(log, ['B start', 'B end', 'close:2', 'A']);
  });

  test('calls on the same login run together without closing', () async {
    final log = <String>[];
    final gate = LoginSwitchGate((id) async => log.add('close:$id'));
    final hold = Completer<void>();
    final first = gate.run(1, () => hold.future);
    final second = gate.run(1, () async => log.add('second'));
    await second;
    expect(log, ['second']);
    hold.complete();
    await first;
  });

  test('two waiting logins switch one at a time', () async {
    final log = <String>[];
    final gate = LoginSwitchGate((id) async => log.add('close:$id'));
    final hold = Completer<void>();
    final running = gate.run(1, () async {
      await hold.future;
      log.add('1 end');
    });
    await Future<void>.delayed(Duration.zero);
    final two = gate.run(2, () async {
      log.add('2');
      await Future<void>.delayed(Duration.zero);
      log.add('2 end');
    });
    final three = gate.run(3, () async => log.add('3'));
    await Future<void>.delayed(Duration.zero);
    hold.complete();
    await Future.wait([running, two, three]);
    // 2 and 3 never overlap, and each switch closes the login before it.
    final i2 = log.indexOf('2');
    final i2e = log.indexOf('2 end');
    final i3 = log.indexOf('3');
    expect(i3 > i2e || i2 > i3, isTrue, reason: log.toString());
    expect(log.first, '1 end');
    expect(log[1], 'close:1');
    expect(log.where((e) => e.startsWith('close:')).length, 2);
  });

  test('an error in a call still frees the gate', () async {
    final gate = LoginSwitchGate((_) async {});
    await expectLater(
      gate.run(1, () async => throw StateError('x')),
      throwsStateError,
    );
    expect(await gate.run(2, () async => 7), 7);
  });
}
