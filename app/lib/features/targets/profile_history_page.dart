import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/targets/profile_history_providers.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';

/// The "Profile history" timeline of one account (FR-84): every saved
/// version of its profile, newest first, with the picture, name, bio and
/// link, and a chip for what changed since the version before.
class ProfileHistoryPage extends ConsumerWidget {
  /// Creates the page.
  const ProfileHistoryPage({
    required this.targetId,
    required this.username,
    super.key,
  });

  /// The target.
  final int targetId;

  /// Its username (the avatar letter when a version has no picture).
  final String username;

  /// Opens the page above the current screen.
  static Future<void> open(
    BuildContext context, {
    required int targetId,
    required String username,
  }) => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) =>
          ProfileHistoryPage(targetId: targetId, username: username),
    ),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final versions = ref.watch(profileHistoryProvider(targetId));
    return Scaffold(
      appBar: AppBar(title: Text(l10n.phTitle)),
      body: versions.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => EmptyState(
          icon: Icons.history_outlined,
          title: l10n.phEmptyTitle,
          body: l10n.phEmptyBody,
        ),
        data: (list) => list.isEmpty
            ? EmptyState(
                icon: Icons.history_outlined,
                title: l10n.phEmptyTitle,
                body: l10n.phEmptyBody,
              )
            : _Timeline(versions: list, username: username),
      ),
    );
  }
}

class _Timeline extends StatelessWidget {
  const _Timeline({required this.versions, required this.username});

  /// Newest first.
  final List<ProfileSnapshot> versions;
  final String username;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    return ListView.separated(
      padding: const EdgeInsetsDirectional.all(StorizeSpacing.screenMargin),
      itemCount: versions.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: StorizeSpacing.s12),
      itemBuilder: (context, i) {
        if (i == versions.length) {
          return Padding(
            padding: const EdgeInsetsDirectional.symmetric(
              vertical: StorizeSpacing.s8,
            ),
            child: Text(
              l10n.phPrivateNote,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          );
        }
        final current = versions[i];
        final previous = i + 1 < versions.length ? versions[i + 1] : null;
        return _VersionCard(
          snapshot: current,
          change: previous == null
              ? null
              : ProfileChange.between(current, previous),
          username: username,
        );
      },
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({
    required this.snapshot,
    required this.change,
    required this.username,
  });

  final ProfileSnapshot snapshot;

  /// What changed since the version before; null for the oldest version.
  final ProfileChange? change;
  final String username;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final locale = Localizations.localeOf(context).toString();
    final date = DateFormat.yMMMd(locale)
        .add_Hm()
        .format(snapshot.takenAt.toLocal());
    final muted = TextStyle(color: scheme.onSurfaceVariant);
    final name = snapshot.displayName;
    final bio = snapshot.biography;
    final link = snapshot.externalUrl;
    final chips = <String>[
      if (change == null) l10n.phChipFirst,
      if (change?.name ?? false) l10n.phChipName,
      if (change?.bio ?? false) l10n.phChipBio,
      if (change?.link ?? false) l10n.phChipLink,
      if (change?.picture ?? false) l10n.phChipPicture,
    ];
    return Material(
      color: scheme.surfaceContainer,
      borderRadius: StorizeRadii.cardRadius,
      child: Padding(
        padding: const EdgeInsetsDirectional.all(StorizeSpacing.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(date, style: theme.textTheme.titleSmall),
            if (chips.isNotEmpty) ...[
              const SizedBox(height: StorizeSpacing.s8),
              Wrap(
                spacing: StorizeSpacing.s8,
                runSpacing: StorizeSpacing.s4,
                children: [
                  for (final c in chips)
                    Chip(
                      label: Text(c),
                      visualDensity: VisualDensity.compact,
                      backgroundColor: scheme.secondaryContainer,
                      side: BorderSide.none,
                    ),
                ],
              ),
            ],
            const SizedBox(height: StorizeSpacing.s12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _Picture(
                  snapshot: snapshot,
                  username: username,
                  semanticsLabel: l10n.phPictureLabel(date),
                ),
                const SizedBox(width: StorizeSpacing.s12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SelectableText(
                        name == null || name.isEmpty ? l10n.phNoName : name,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: name == null || name.isEmpty
                              ? scheme.onSurfaceVariant
                              : null,
                        ),
                      ),
                      const SizedBox(height: StorizeSpacing.s4),
                      SelectableText(
                        bio == null || bio.isEmpty ? l10n.phNoBio : bio,
                        style: bio == null || bio.isEmpty ? muted : null,
                      ),
                      const SizedBox(height: StorizeSpacing.s4),
                      SelectableText(
                        link == null || link.isEmpty ? l10n.phNoLink : link,
                        style: link == null || link.isEmpty
                            ? muted
                            : TextStyle(color: scheme.primary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The saved picture of a version, from private storage, or the letter
/// avatar when none was kept or the file is gone. Tap opens it full screen.
class _Picture extends StatelessWidget {
  const _Picture({
    required this.snapshot,
    required this.username,
    required this.semanticsLabel,
  });

  static const double size = 64;

  final ProfileSnapshot snapshot;
  final String username;
  final String semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final file = _fileOf(snapshot.picFileRef);
    final fallback = StorizeAvatar(
      initial: username.isEmpty ? '?' : username[0],
      size: size,
    );
    if (file == null) return fallback;
    return Semantics(
      button: true,
      label: semanticsLabel,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => _PictureViewer(file: file),
          ),
        ),
        child: ClipOval(
          child: SizedBox.square(
            dimension: size,
            child: Image.file(
              file,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            ),
          ),
        ),
      ),
    );
  }
}

/// The full screen picture (FR-84), zoomable.
class _PictureViewer extends StatelessWidget {
  const _PictureViewer({required this.file});

  final File file;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: Text(l10n.phViewerTitle),
        backgroundColor: const Color(0xFF000000),
        foregroundColor: const Color(0xFFFFFFFF),
      ),
      body: Center(
        child: InteractiveViewer(
          child: Image.file(
            file,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Padding(
              padding: const EdgeInsetsDirectional.all(StorizeSpacing.s24),
              child: Text(
                l10n.phPictureMissing,
                style: const TextStyle(color: Color(0xFFFFFFFF)),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

File? _fileOf(String? ref) {
  if (ref == null || !ref.startsWith('file://')) return null;
  try {
    return File(Uri.parse(ref).toFilePath());
  } on Object {
    return null;
  }
}
