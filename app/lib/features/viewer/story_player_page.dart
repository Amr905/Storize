import 'dart:async';

import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/providers.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_app/features/viewer/story_info_sheet.dart';
import 'package:storize_app/features/viewer/story_media.dart';
import 'package:storize_app/features/viewer/story_providers.dart';
import 'package:storize_app/features/viewer/viewer_action.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_model/storize_model.dart';

/// How long a photo story stays on screen.
const Duration storyPlayPhotoDuration = Duration(seconds: 5);

/// FR-87: plays saved stories in order like Instagram. Photos last
/// [storyPlayPhotoDuration], videos play to their end. Tap the right third for
/// the next story, the left third (in the reading direction) for the previous
/// one, hold to pause, swipe down to close. After the last story of an account
/// the next account follows; after the last story the player closes.
class StoryPlayerPage extends ConsumerStatefulWidget {
  /// Creates the player for [query].
  const StoryPlayerPage({required this.query, super.key});

  /// Which stories to play.
  final StoryPlayQuery query;

  @override
  ConsumerState<StoryPlayerPage> createState() => _StoryPlayerPageState();
}

class _Entry {
  _Entry(this.item, this.group);
  final ContentWithMedia item;
  final int group;
}

class _StoryPlayerPageState extends ConsumerState<StoryPlayerPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _timer;

  List<_Entry>? _entries;
  List<String> _names = const [];
  int _index = 0;
  bool _muted = false;
  bool _busy = false;

  /// Reasons the story does not advance.
  bool _held = false;
  bool _background = false;
  int _modals = 0;

  /// The story that already asked to advance (a video can report its end
  /// more than once).
  int? _advancedFrom;

  /// Progress of the current story, 0 to 1.
  final ValueNotifier<double> _progress = ValueNotifier<double>(0);

  bool get _paused => _held || _background || _modals > 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = AnimationController(vsync: this, duration: storyPlayPhotoDuration)
      ..addListener(() => _progress.value = _timer.value)
      ..addStatusListener((s) {
        if (s == AnimationStatus.completed) _next();
      });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _setPause(() => _background = state != AppLifecycleState.resumed);
  }

  /// Applies a pause-reason change and stops or resumes the photo timer.
  void _setPause(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    if (_paused) {
      _timer.stop();
    } else if (_timerDriven && _timer.value < 1) {
      _timer.forward();
    }
  }

  /// The current story is run by the timer (photos, and anything broken).
  bool _timerDriven = true;

  _Entry? get _current {
    final e = _entries;
    return e == null || _index >= e.length ? null : e[_index];
  }

  void _close() {
    if (!mounted) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(Routes.libraryPath);
    }
  }

  void _show(int index) {
    final entries = _entries!;
    setState(() => _index = index);
    _advancedFrom = null;
    _progress.value = 0;
    final media = entries[index].item.media.firstOrNull;
    _timerDriven = media?.mediaType != MediaType.video;
    _timer
      ..stop()
      ..value = 0;
    if (_timerDriven && !_paused) _timer.forward(from: 0);
    unawaited(
      ref
          .read(storyViewerActionsProvider)
          .markViewed(entries[index].item.content.id)
          .catchError((Object _) {}),
    );
  }

  void _next() {
    final entries = _entries;
    if (entries == null || !mounted) return;
    if (_advancedFrom == _index) return;
    _advancedFrom = _index;
    if (_index + 1 < entries.length) {
      _show(_index + 1);
    } else {
      _close();
    }
  }

  void _previous() {
    if (_entries == null) return;
    // The first story starts over.
    _show(_index > 0 ? _index - 1 : 0);
  }

  /// A video that cannot be played falls back to the timer.
  void _unplayable() {
    if (_timerDriven || !mounted) return;
    _timerDriven = true;
    if (!_paused) _timer.forward(from: 0);
  }

  void _onVideoProgress(double p) {
    if (!mounted || _timerDriven) return;
    _progress.value = p.clamp(0, 1);
    if (p >= 0.995 && !_paused) _next();
  }

  void _snack(String text) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _share(ContentWithMedia item) async {
    final l10n = AppLocalizations.of(context);
    final files = [
      for (final m in item.media)
        if (m.status == MediaFileStatus.done && m.contentUri != null)
          ShareFile(contentUri: m.contentUri!, mediaType: m.mediaType),
    ];
    if (files.isEmpty) {
      _snack(l10n.storyShareNothing);
      return;
    }
    _setPause(() => _modals++);
    try {
      await ref.read(shareServiceProvider).share(files);
    } on Object {
      if (mounted) _snack(l10n.storyShareFailed);
    }
    _setPause(() => _modals--);
  }

  Future<void> _info(ContentWithMedia item, String username) async {
    _setPause(() => _modals++);
    await showStoryInfoSheet(context, item: item, username: username);
    _setPause(() => _modals--);
  }

  Future<void> _delete({
    required String title,
    required String body,
    required String confirmLabel,
  }) async {
    final entries = _entries;
    final current = _current;
    if (_busy || entries == null || current == null) return;
    final l10n = AppLocalizations.of(context);
    _setPause(() => _modals++);
    final ok = await ConfirmDialog.show(
      context,
      title: title,
      body: body,
      confirmLabel: confirmLabel,
      cancelLabel: l10n.storyCancel,
      destructive: true,
    );
    if (!ok || !mounted || _busy) {
      _setPause(() => _modals--);
      return;
    }
    final id = current.item.content.id;
    setState(() => _busy = true);
    var deleted = false;
    try {
      deleted = await ref.read(storyViewerActionsProvider).delete(id);
    } on Object {
      deleted = false;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!deleted) {
      _setPause(() => _modals--);
      _snack(l10n.storyDeleteFailed);
      return;
    }
    _snack(l10n.storyDeleted);
    final at = _index;
    final remaining = [...entries]..removeAt(at);
    if (remaining.isEmpty) {
      _close();
      return;
    }
    _entries = remaining;
    _modals--;
    _show(at.clamp(0, remaining.length - 1));
  }

  String _ago(AppLocalizations l10n, DateTime postedAt, DateTime now) {
    final d = now.difference(postedAt);
    if (d.inMinutes < 1) return l10n.storyAgoJustNow;
    if (d.inHours < 1) return l10n.storyAgoMinutes(d.inMinutes);
    if (d.inDays < 1) return l10n.storyAgoHours(d.inHours);
    return l10n.storyAgoDays(d.inDays);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final colors = StorizeColors.of(context);
    final onScrim = colors.onMediaScrim;
    final async = ref.watch(storyPlayQueueProvider(widget.query));

    final groups = async.value;
    if (_entries == null && groups != null && groups.isNotEmpty) {
      _entries = [
        for (var g = 0; g < groups.length; g++)
          for (final item in groups[g].items) _Entry(item, g),
      ];
      _names = [for (final g in groups) g.username];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _show(0);
      });
    }

    final entries = _entries;
    if (entries == null) {
      return Scaffold(
        backgroundColor: scheme.scrim,
        body: SafeArea(
          child: Stack(
            children: [
              Center(
                child: groups != null
                    ? _EmptyPlayer(onClose: _close)
                    : async.hasError
                    ? const SizedBox.shrink()
                    : CircularProgressIndicator(
                        semanticsLabel: l10n.storyLoading,
                      ),
              ),
              if (groups == null || groups.isEmpty)
                PositionedDirectional(
                  top: StorizeSpacing.s8,
                  end: StorizeSpacing.s8,
                  child: _CloseButton(onPressed: _close),
                ),
            ],
          ),
        ),
      );
    }

    final entry = entries[_index];
    final item = entry.item;
    final media = item.media.firstOrNull;
    final isVideo = media?.mediaType == MediaType.video;
    final username = _names[entry.group];
    final now = ref.watch(clockProvider).now();
    final initial = username.isEmpty ? '?' : username[0].toUpperCase();
    // The progress bars cover the stories of the current account.
    final first = entries.indexWhere((e) => e.group == entry.group);
    final last = entries.lastIndexWhere((e) => e.group == entry.group);
    final count = last - first + 1;
    final position = _index - first;

    return Scaffold(
      backgroundColor: scheme.scrim,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) _close();
        },
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(
                  StorizeSpacing.s8,
                  StorizeSpacing.s8,
                  StorizeSpacing.s8,
                  0,
                ),
                child: Semantics(
                  container: true,
                  label: l10n.playSegments(position + 1, count),
                  excludeSemantics: true,
                  child: ValueListenableBuilder<double>(
                    valueListenable: _progress,
                    builder: (context, progress, _) => Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsetsDirectional.symmetric(
                                horizontal: StorizeSpacing.s4 / 2,
                              ),
                              child: ClipRRect(
                                borderRadius: StorizeRadii.fullRadius,
                                child: LinearProgressIndicator(
                                  key: ValueKey('play-bar-$i'),
                                  minHeight: 2,
                                  value: i < position
                                      ? 1
                                      : i == position
                                      ? progress
                                      : 0,
                                  color: onScrim,
                                  backgroundColor: onScrim.withValues(
                                    alpha: 0.4,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: StorizeSpacing.s16,
                  vertical: StorizeSpacing.s8,
                ),
                child: Row(
                  children: [
                    CircleAvatar(child: Text(initial)),
                    const SizedBox(width: StorizeSpacing.s12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.storyAccount(username),
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: onScrim),
                          ),
                          Text(
                            l10n.storyPostedLine(
                              MaterialLocalizations.of(context).formatTimeOfDay(
                                TimeOfDay.fromDateTime(
                                  item.content.postedAt.toLocal(),
                                ),
                              ),
                              _ago(l10n, item.content.postedAt, now),
                            ),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: onScrim.withValues(alpha: 0.85),
                                ),
                          ),
                        ],
                      ),
                    ),
                    if (isVideo)
                      IconButton(
                        constraints: const BoxConstraints(
                          minWidth: StorizeSpacing.minTouchTarget,
                          minHeight: StorizeSpacing.minTouchTarget,
                        ),
                        tooltip: _muted ? l10n.storyUnmute : l10n.storyMute,
                        color: onScrim,
                        icon: Icon(
                          _muted
                              ? Icons.volume_off_rounded
                              : Icons.volume_up_rounded,
                        ),
                        onPressed: () => setState(() => _muted = !_muted),
                      ),
                    _CloseButton(onPressed: _close),
                  ],
                ),
              ),
              Expanded(
                child: Semantics(
                  customSemanticsActions: {
                    CustomSemanticsAction(label: l10n.playNext): _next,
                    CustomSemanticsAction(label: l10n.playPrevious): _previous,
                  },
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: StoryMediaView(
                          key: ValueKey(item.content.id),
                          item: item,
                          active: !_paused,
                          muted: _muted,
                          playMode: true,
                          onPrevious: _previous,
                          onNext: _next,
                          onHoldStart: () => _setPause(() => _held = true),
                          onHoldEnd: () => _setPause(() => _held = false),
                          onUnplayable: _unplayable,
                          onRemove: () => unawaited(
                            _delete(
                              title: l10n.storyMissingTitle,
                              body: l10n.storyMissingBody,
                              confirmLabel: l10n.storyRemoveFromLibrary,
                            ),
                          ),
                          onProgress: _onVideoProgress,
                        ),
                      ),
                      if (_paused)
                        Center(
                          child: IgnorePointer(
                            child: DecoratedBox(
                              key: const ValueKey('play-paused'),
                              decoration: BoxDecoration(
                                color: colors.mediaScrim,
                                shape: BoxShape.circle,
                              ),
                              child: Padding(
                                padding: const EdgeInsetsDirectional.all(
                                  StorizeSpacing.s12,
                                ),
                                child: Icon(
                                  Icons.pause_rounded,
                                  size: 32,
                                  color: onScrim,
                                  semanticLabel: l10n.playPaused,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: StorizeSpacing.s8,
                ),
                child: Row(
                  children: [
                    ViewerAction(
                      icon: Icons.share_outlined,
                      label: l10n.storyShare,
                      color: onScrim,
                      onPressed: _busy ? null : () => unawaited(_share(item)),
                    ),
                    ViewerAction(
                      icon: Icons.info_outline_rounded,
                      label: l10n.storyInfo,
                      color: onScrim,
                      onPressed: () => unawaited(_info(item, username)),
                    ),
                    ViewerAction(
                      icon: Icons.delete_outline_rounded,
                      label: l10n.storyDelete,
                      color: onScrim,
                      onPressed: _busy
                          ? null
                          : () => unawaited(
                              _delete(
                                title: l10n.storyDeleteTitle,
                                body: l10n.storyDeleteBody,
                                confirmLabel: l10n.storyDelete,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    constraints: const BoxConstraints(
      minWidth: StorizeSpacing.minTouchTarget,
      minHeight: StorizeSpacing.minTouchTarget,
    ),
    tooltip: AppLocalizations.of(context).storyClose,
    color: StorizeColors.of(context).onMediaScrim,
    icon: const Icon(Icons.close_rounded),
    onPressed: onPressed,
  );
}

class _EmptyPlayer extends StatelessWidget {
  const _EmptyPlayer({required this.onClose});

  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final onScrim = StorizeColors.of(context).onMediaScrim;
    return Padding(
      padding: const EdgeInsetsDirectional.all(StorizeSpacing.s24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.play_circle_outline_rounded, size: 48, color: onScrim),
          const SizedBox(height: StorizeSpacing.s12),
          Text(
            l10n.playEmptyTitle,
            textAlign: TextAlign.center,
            style: text.titleMedium?.copyWith(color: onScrim),
          ),
          const SizedBox(height: StorizeSpacing.s8),
          Text(
            l10n.playEmptyBody,
            textAlign: TextAlign.center,
            style: text.bodyMedium?.copyWith(color: onScrim),
          ),
        ],
      ),
    );
  }
}
