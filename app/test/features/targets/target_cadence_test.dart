// T-066 (FR-83): the "Check frequency" row and sheet on S-09.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_model/storize_model.dart';

import 'target_detail_rig.dart';

AppLocalizations _l10n(WidgetTester t) =>
    AppLocalizations.of(t.element(find.byType(Scaffold).first));

Future<void> _scrollToRow(WidgetTester t) async {
  await t.scrollUntilVisible(
    find.byKey(const ValueKey('check-frequency-value')),
    200,
    scrollable: find.byType(Scrollable).first,
  );
}

String _value(WidgetTester t) =>
    t.widget<Text>(find.byKey(const ValueKey('check-frequency-value'))).data ??
    '';

void main() {
  testWidgets('a quiet account shows Auto with the long interval', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k');
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    final l10n = _l10n(t);
    expect(find.text(l10n.tdtCheckFreqLabel), findsWidgets);
    expect(_value(t), l10n.tdtCheckFreqAutoValue(l10n.cadenceEveryHours(6)));
    expect(_value(t), 'Auto · every 6 h');
  });

  testWidgets('an active account shows its computed interval', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k');
    // 8 stories over 4 days: at least one a day, on 3+ days.
    for (var i = 0; i < 8; i++) {
      await rig.addContent(
        target,
        postedAt: detailNow.subtract(Duration(days: i % 4, hours: 1)),
      );
    }
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    expect(_value(t), 'Auto · every 30 min');
  });

  testWidgets('an override shows its name, not Auto', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k', cadence: CheckCadence.rarely);
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    expect(_value(t), 'Rarely');
  });

  testWidgets('the sheet lists the four choices with descriptions', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k');
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    final l10n = _l10n(t);
    await t.tap(find.byTooltip(l10n.tdtCheckFreqLabel));
    await t.pumpAndSettle();

    expect(find.text(l10n.tdtCheckFreqAutoHint), findsOneWidget);
    expect(find.text(l10n.tdtCheckFreqOften), findsOneWidget);
    expect(find.text(l10n.tdtCheckFreqOftenHint), findsOneWidget);
    expect(find.text(l10n.tdtCheckFreqRarelyHint), findsOneWidget);
    // Normal names the global story interval (30 min by default).
    expect(
      find.text(l10n.tdtCheckFreqNormalHint('every 30 min')),
      findsOneWidget,
    );
    expect(find.text('Auto · every 6 h'), findsWidgets);
  });

  testWidgets('choosing Often saves it and the row follows', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k');
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    final l10n = _l10n(t);
    await t.tap(find.byTooltip(l10n.tdtCheckFreqLabel));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.tdtCheckFreqOften));
    await t.pumpAndSettle();

    expect(
      (await rig.targets.getById(target.id))!.checkCadence,
      CheckCadence.often,
    );
    await _scrollToRow(t);
    expect(_value(t), 'Often');
  });

  testWidgets('choosing Auto again clears the override', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k', cadence: CheckCadence.often);
    await pumpDetail(t, rig: rig, targetId: target.id);
    await _scrollToRow(t);
    final l10n = _l10n(t);
    await t.tap(find.byTooltip(l10n.tdtCheckFreqLabel));
    await t.pumpAndSettle();
    await t.tap(find.text(l10n.tdtCheckFreqAutoHint));
    await t.pumpAndSettle();
    expect(
      (await rig.targets.getById(target.id))!.checkCadence,
      CheckCadence.auto,
    );
  });

  testWidgets('no row when stories are not tracked', (t) async {
    final rig = DetailRig();
    await rig.addAccount();
    final target = await rig.addTarget('nour_k', trackStories: false);
    await pumpDetail(t, rig: rig, targetId: target.id);
    expect(find.byKey(const ValueKey('check-frequency-value')), findsNothing);
  });
}
