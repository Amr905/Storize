// T-072: an account the look-up gave up on is visible, with Try again and
// Remove, on the Accounts row, the detail page and the Health screen.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/health/health_page.dart';
import 'package:storize_app/features/health/health_view.dart';
import 'package:storize_app/features/targets/target_list_row.dart';
import 'package:storize_app/features/targets/targets_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import '../health/health_rig.dart';
import 'target_detail_rig.dart';
import 'targets_rig.dart';

Target _gaveUp(Target t, {String reason = LookupFailures.reasonSchema}) =>
    t.copyWith(
      status: TargetStatus.error,
      statusReason: reason,
      lastCheckCode: LookupFailures.gaveUpCode,
    );

void main() {
  testWidgets('Accounts row: chip and note, no swipe', (t) async {
    final rig = TargetsRig();
    await rig.addAccount();
    final target = await rig.addTarget('stuck_k');
    await rig.targets.update(_gaveUp(target));
    await pumpTargets(t, rig: rig);
    final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));

    expect(find.text(l10n.tgtStatusLookupFailed), findsOneWidget);
    expect(find.text(l10n.tgtMetaLookupFailed('stuck_k')), findsOneWidget);
    expect(find.text(l10n.tgtStatusPending), findsNothing);
    expect(
      t.widget<TargetListRow>(find.byType(TargetListRow)).swipeAction,
      isNull,
    );
  });

  group('detail page', () {
    testWidgets('card shows the reason, Try again and Remove', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('stuck_k');
      await rig.targets.update(_gaveUp(target));
      await pumpDetail(t, rig: rig, targetId: target.id);
      final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));

      expect(find.text(l10n.tdtLookupFailedTitle('stuck_k')), findsOneWidget);
      expect(find.text(l10n.tdtLookupFailedSchema), findsOneWidget);
      expect(find.text(l10n.tdtLookupTryAgain), findsOneWidget);
      expect(find.widgetWithText(TextButton, l10n.tdtRemove), findsOneWidget);
    });

    testWidgets('the unknown reason has its own text', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('stuck_k');
      await rig.targets.update(
        _gaveUp(target, reason: LookupFailures.reasonUnknown),
      );
      await pumpDetail(t, rig: rig, targetId: target.id);
      final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));
      expect(find.text(l10n.tdtLookupFailedUnknown), findsOneWidget);
    });

    testWidgets('Try again calls the retry with the target id', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('stuck_k');
      await rig.targets.update(_gaveUp(target));
      final calls = <int>[];
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        extra: [
          retryLookupProvider.overrideWithValue((id) async {
            calls.add(id);
            return const ResolvePendingResult();
          }),
        ],
      );
      final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));
      await t.ensureVisible(find.text(l10n.tdtLookupTryAgain));
      await t.tap(find.text(l10n.tdtLookupTryAgain));
      await t.pumpAndSettle();
      expect(calls, [target.id]);
    });

    testWidgets('a failing retry shows a snackbar and re-enables', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('stuck_k');
      await rig.targets.update(_gaveUp(target));
      await pumpDetail(
        t,
        rig: rig,
        targetId: target.id,
        extra: [
          retryLookupProvider.overrideWithValue(
            (id) async => throw StateError('boom'),
          ),
        ],
      );
      final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));
      await t.tap(find.text(l10n.tdtLookupTryAgain));
      await t.pumpAndSettle();
      expect(find.text(l10n.tgtUpdateFailed), findsOneWidget);
      expect(find.text(l10n.tdtLookupTryAgain), findsOneWidget);
    });

    testWidgets('the real retry resets and resolves the account', (t) async {
      final rig = DetailRig();
      await rig.addAccount();
      final target = await rig.addTarget('stuck_k');
      await rig.targets.update(
        _gaveUp(target).copyWith(
          remoteUserId: AddTarget.pendingRemoteUserId('stuck_k'),
        ),
      );
      rig.platform.resolveUserResults.addOk(
        const RemoteUser(
          remoteUserId: '77',
          username: 'stuck_k',
          followedByViewer: true,
          blockedByViewer: false,
        ),
      );
      await pumpDetail(t, rig: rig, targetId: target.id);
      final l10n = AppLocalizations.of(t.element(find.byType(Scaffold).first));
      await t.runAsync(() async {
        await t.tap(find.text(l10n.tdtLookupTryAgain));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await t.pumpAndSettle();
      final after = (await rig.targets.getById(target.id))!;
      expect(after.status, TargetStatus.active);
      expect(after.remoteUserId, '77');
      expect(find.text(l10n.tdtLookupTryAgain), findsNothing);
    });
  });

  group('Health', () {
    test('maps to a failed result with the lookup code', () {
      const row = HealthTarget(
        id: 1,
        username: 'a',
        status: TargetStatus.error,
        lastCode: LookupFailures.gaveUpCode,
        savedToday: 0,
      );
      final r = healthResultOf(row);
      expect(r.kind, HealthResultKind.failed);
      expect(r.code, LookupFailures.gaveUpCode);
    });

    testWidgets('the row says why', (t) async {
      final model = FakeHealthReadModel(
        healthSnapshot(
          paused: false,
          targets: const [
            HealthTarget(
              id: 1,
              username: 'stuck_k',
              status: TargetStatus.error,
              lastCode: LookupFailures.gaveUpCode,
              savedToday: 0,
            ),
          ],
        ),
      );
      await t.pumpWidget(
        healthApp(home: const HealthPage(), overrides: healthOverrides(model)),
      );
      await t.pumpAndSettle();
      final l10n = AppLocalizations.of(t.element(find.byType(HealthPage)));
      expect(find.text('@stuck_k'), findsOneWidget);
      expect(
        find.text(l10n.hltResultFailed(l10n.hltReasonLookupFailed)),
        findsOneWidget,
      );
      await t.pumpWidget(const SizedBox());
    });
  });
}
