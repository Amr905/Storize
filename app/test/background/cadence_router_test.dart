// T-066 (FR-83): a background story check with nothing due is cheap.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/background/background_dispatcher.dart';
import 'package:storize_data/scheduler/scheduler.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

import '../core/composition_rig.dart';

void main() {
  late CompositionRig rig;

  setUp(() => rig = CompositionRig(background: true, closeDbOnDispose: false));
  tearDown(() => rig.dispose());

  Future<bool> run(String task, [Map<String, dynamic>? input]) =>
      runBackgroundTask(
        task,
        input,
        compose: (_) async => rig.composition,
        openDiagnostics: () async => rig.diagnostics,
        prepareIsolate: () {},
        hardLimit: const Duration(seconds: 5),
      );

  Future<Target> addChecked(Duration ago, {String id = 'u1'}) async {
    await rig.composition.accounts.upsert(
      LoginAccount(
        id: LoginAccount.unsavedId,
        platform: PlatformId.instagram,
        remoteUserId: 'me',
        username: 'me',
        status: AccountStatus.active,
        connectedAt: t0,
      ),
    );
    return rig.composition.targets.insert(
      Target(
        id: Target.unsavedId,
        platform: PlatformId.instagram,
        remoteUserId: id,
        username: 'user_$id',
        category: TargetCategory.public,
        postsWatermarkAt: t0,
        addedAt: t0.subtract(const Duration(days: 90)),
        lastStoriesCheckAt: rig.clock.now().subtract(ago),
      ),
    );
  }

  test(
    'nothing due: no traffic, no run row, no stamp, no governor charge',
    () async {
      final target = await addChecked(const Duration(minutes: 10));
      final done = await run(TaskNames.checkStories);

      expect(done, isTrue);
      expect(rig.network.sends, 0);
      expect(
        await rig.composition.checkRuns.lastFinished(CheckScope.stories),
        isNull,
      );
      expect(
        (await rig.composition.targets.getById(target.id))!.lastStoriesCheckAt,
        target.lastStoriesCheckAt,
      );
      final account = (await rig.composition.accounts.getPrimary())!;
      expect(await rig.composition.leases.read(account.id), isNull);
    },
  );

  test('the due count is zero, so no "Checking" notice is shown', () async {
    await addChecked(const Duration(minutes: 10));
    expect(await rig.composition.runCheck.dueStoryCount(), 0);
  });

  test('a manual check of all ignores the cadence', () async {
    await addChecked(const Duration(minutes: 10));
    // The manual task reaches the platform (the test network refuses it), so
    // a run row exists, which a skipped idle run would not leave.
    await run(TaskNames.checkStories, {TaskNames.inputManual: true});
    expect(
      await rig.composition.checkRuns.lastFinished(CheckScope.stories),
      isNotNull,
    );
  });
}
