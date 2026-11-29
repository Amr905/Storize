import 'package:flutter_test/flutter_test.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_model/storize_model.dart';
import 'package:workmanager/workmanager.dart';

final class _OneOff {
  _OneOff(this.unique, this.task, this.policy, this.input, this.delay);
  final String unique;
  final String task;
  final ExistingWorkPolicy policy;
  final Map<String, dynamic>? input;
  final Duration? delay;
}

final class _Client implements WorkmanagerClient {
  final List<_OneOff> calls = [];

  @override
  Future<void> registerOneOff(
    String uniqueName,
    String taskName, {
    required Constraints constraints,
    required ExistingWorkPolicy policy,
    Map<String, dynamic>? inputData,
    bool expedited = false,
    Duration? initialDelay,
  }) async => calls.add(
    _OneOff(uniqueName, taskName, policy, inputData, initialDelay),
  );

  @override
  Future<void> registerPeriodic(
    String uniqueName,
    String taskName, {
    required Duration frequency,
    required Constraints constraints,
    Duration? initialDelay,
    ExistingPeriodicWorkPolicy policy = ExistingPeriodicWorkPolicy.update,
  }) async {}

  @override
  Future<void> cancelAll() async {}

  @override
  Future<void> cancelByUniqueName(String uniqueName) async {}
}

void main() {
  test('a carry-over is a one-off check with the keep policy', () async {
    final client = _Client();
    await WorkmanagerScheduler(client).scheduleCarryOver(
      scope: CheckScope.stories,
      delay: const Duration(minutes: 20),
    );
    final call = client.calls.single;
    expect(call.unique, 'carry-over-stories');
    expect(call.task, TaskNames.checkStories);
    expect(call.policy, ExistingWorkPolicy.keep);
    expect(call.delay, const Duration(minutes: 20));
    expect(call.input, {TaskNames.inputCarryOver: 1});
  });

  test('the unique name is per scope and slot', () async {
    final client = _Client();
    final scheduler = WorkmanagerScheduler(client);
    await scheduler.scheduleCarryOver(
      scope: CheckScope.posts,
      delay: Duration.zero,
    );
    await scheduler.scheduleCarryOver(
      scope: CheckScope.posts,
      delay: Duration.zero,
      slot: 2,
    );
    expect(
      [for (final c in client.calls) c.unique],
      [
        'carry-over-posts',
        'carry-over-posts-2',
      ],
    );
    expect(client.calls.last.task, TaskNames.checkPosts);
    expect(client.calls.last.input, {TaskNames.inputCarryOver: 2});
  });

  test('scope all has no carry-over task', () {
    expect(
      () => WorkmanagerScheduler(_Client()).scheduleCarryOver(
        scope: CheckScope.all,
        delay: Duration.zero,
      ),
      throwsArgumentError,
    );
  });
}
