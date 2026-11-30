import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_app/features/targets/target_detail_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// "every 30 min" or "every 3 h" for [interval] (FR-83).
String cadenceEveryText(AppLocalizations l10n, Duration interval) {
  final minutes = interval.inMinutes;
  return minutes >= 60 && minutes % 60 == 0
      ? l10n.cadenceEveryHours(minutes ~/ 60)
      : l10n.cadenceEveryMin(minutes);
}

/// The interval the app uses for the stories of one target now (FR-83), from
/// its check frequency, the stories saved in the last 30 days and the global
/// story interval. Null when the target is gone. Local reads only.
final FutureProviderFamily<Duration?, int> targetStoryIntervalProvider =
    FutureProvider.autoDispose.family<Duration?, int>((ref, id) async {
      final target = ref.watch(targetDetailTargetProvider(id)).value;
      if (target == null) return null;
      // New stories change the count, so they refresh the value.
      ref.watch(targetDetailContentProvider(id));
      final settings = await ref.watch(settingsStreamProvider.future);
      final now = ref.read(clockProvider).now();
      final repo = ref.read(contentRepoProvider);
      final activity = repo is StoryActivityRepo
          ? (await (repo as StoryActivityRepo).storyActivity(now))[id]
          : null;
      return StoryCadence.intervalFor(
        target,
        now,
        normal: Duration(minutes: settings.storyIntervalMin),
        activity: activity,
      );
    });

/// The label of a check frequency choice.
String cadenceLabel(AppLocalizations l10n, CheckCadence c) => switch (c) {
  CheckCadence.auto => l10n.tdtCheckFreqAuto,
  CheckCadence.often => l10n.tdtCheckFreqOften,
  CheckCadence.normal => l10n.tdtCheckFreqNormal,
  CheckCadence.rarely => l10n.tdtCheckFreqRarely,
};
