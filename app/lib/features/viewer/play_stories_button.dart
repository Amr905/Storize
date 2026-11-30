import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';

/// App-bar button that plays the saved stories of one account (FR-87).
class PlayStoriesButton extends StatelessWidget {
  /// Creates the button for [targetId].
  const PlayStoriesButton({required this.targetId, super.key});

  /// The account to play.
  final int targetId;

  @override
  Widget build(BuildContext context) => IconButton(
    constraints: const BoxConstraints(
      minWidth: StorizeSpacing.minTouchTarget,
      minHeight: StorizeSpacing.minTouchTarget,
    ),
    tooltip: AppLocalizations.of(context).playStoriesTooltip,
    icon: const Icon(Icons.play_circle_outline_rounded),
    onPressed: () => unawaited(
      context.push(Routes.storyPlayLocation(targetIds: {targetId})),
    ),
  );
}
