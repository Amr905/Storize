import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/core/ui_state.dart';
import 'package:storize_app/core/ui_state_view.dart';
import 'package:storize_app/features/account/account_health.dart';
import 'package:storize_app/features/account/account_providers.dart';
import 'package:storize_app/features/backup/backup_rows.dart';
import 'package:storize_app/features/logins/logins_row.dart';
import 'package:storize_app/features/settings/app_lock_row.dart';
import 'package:storize_app/features/settings/appearance_control.dart';
import 'package:storize_app/features/settings/hide_from_gallery_rows.dart';
import 'package:storize_app/features/settings/settings_format.dart';
import 'package:storize_app/features/settings/settings_providers.dart';
import 'package:storize_app/features/settings/settings_sheets.dart';
import 'package:storize_app/features/storage/storage_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/deep_link.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_data/update/update.dart';
import 'package:storize_domain/storize_domain.dart';

/// S-12: every setting in one place (FR-50).
class SettingsPage extends ConsumerStatefulWidget {
  /// Creates the page, optionally scrolled to [section].
  const SettingsPage({this.section, super.key});

  /// Section to scroll to (from `?section=`).
  final SettingsSection? section;

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  final GlobalKey _storageKey = GlobalKey();
  final _scroll = ScrollController();
  bool _scrolledToSection = false;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _scrollToSectionOnce() {
    if (_scrolledToSection || widget.section != SettingsSection.storage) {
      return;
    }
    _scrolledToSection = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final target = _storageKey.currentContext;
      if (target != null && target.mounted) {
        Scrollable.ensureVisible(target);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final settings = ref.watch(settingsStreamProvider);
    final ui = settings.toUiState(
      retry: () => ref.invalidate(settingsStreamProvider),
    );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.screenSettings)),
      body: UiStateView<AppSettings>(
        state: ui,
        builder: (context, s) {
          _scrollToSectionOnce();
          return _content(context, s);
        },
      ),
    );
  }

  Widget _content(BuildContext context, AppSettings s) {
    final l10n = AppLocalizations.of(context);
    final actions = ref.read(settingsActionsProvider);
    final storage = ref.watch(settingsStorageProvider);
    final update = ref.watch(updateStateProvider).value;
    final version = ref.watch(appVersionProvider);

    final Widget? updateRow = switch (update) {
      UpdateAvailable(:final version) => SettingRow.value(
        title: l10n.setUpdateAvailable,
        value: l10n.setUpdateVersion(version),
      ),
      UpdateRequired(:final version) => SettingRow.value(
        title: l10n.setUpdateRequired,
        value: l10n.setUpdateVersion(version),
      ),
      _ => null,
    };

    return ListView(
      controller: _scroll,
      children: [
        _SectionHeader(l10n.setSectionAppearance, first: true),
        const AppearanceControl(),
        _SectionHeader(l10n.setSectionInstagram),
        const _SectionCard(children: [_AccountRow(), LoginsRow()]),
        _SectionHeader(l10n.setSectionChecking),
        _SectionCard(
          children: [
            _ValueRow(
              title: l10n.setStoryInterval,
              value: intervalLabel(l10n, s.storyIntervalMin),
              onTap: () => unawaited(_pickStoryInterval(s)),
            ),
            _ValueRow(
              title: l10n.setPostInterval,
              value: intervalLabel(l10n, s.postIntervalMin),
              subtitle: s.postIntervalMin == 60
                  ? l10n.setPostOneHourWarning
                  : null,
              onTap: () => unawaited(_pickPostInterval(s)),
            ),
            _ValueRow(
              title: l10n.setRequestPace,
              subtitle: l10n.setRequestPaceHint,
              value: requestPaceLabel(l10n, s.requestPace),
              onTap: () => unawaited(_pickRequestPace(s)),
            ),
            SettingRow.toggle(
              title: l10n.setWifiOnly,
              subtitle: l10n.setWifiOnlyHint,
              switchValue: s.wifiOnly,
              onChanged: (on) => unawaited(actions.setWifiOnly(on: on)),
            ),
            SettingRow.navigation(
              title: l10n.setKeepRunning,
              subtitle: l10n.setKeepRunningHint,
              onTap: () => unawaited(context.push(Routes.setupPath)),
            ),
          ],
        ),
        _SectionHeader(l10n.setSectionNotifications),
        _SectionCard(
          children: [
            _ValueRow(
              title: l10n.setNotifyMode,
              subtitle: l10n.setNotifyModeHint,
              value: notifyModeLabel(l10n, s.notificationMode),
              onTap: () => unawaited(_pickNotifyMode(s)),
            ),
            if (s.notificationMode == NotificationMode.daily)
              _ValueRow(
                title: l10n.setSummaryTime,
                value: MaterialLocalizations.of(context).formatTimeOfDay(
                  TimeOfDay(
                    hour: s.summaryTime.hour,
                    minute: s.summaryTime.minute,
                  ),
                ),
                onTap: () => unawaited(_pickSummaryTime(s)),
              ),
            // The content toggles apply to "Per item" only (FR-78).
            if (s.notificationMode == NotificationMode.perItem) ...[
              SettingRow.toggle(
                title: l10n.setNotifyStories,
                switchValue: s.notifyStories,
                onChanged: (on) => unawaited(actions.setNotifyStories(on: on)),
              ),
              SettingRow.toggle(
                title: l10n.setNotifyPosts,
                switchValue: s.notifyPosts,
                onChanged: (on) => unawaited(actions.setNotifyPosts(on: on)),
              ),
            ],
            SettingRow.toggle(
              title: l10n.setNotifyLogin,
              subtitle: s.notifyLogin ? null : l10n.setNotifyLoginOffWarning,
              switchValue: s.notifyLogin,
              onChanged: (on) => unawaited(actions.setNotifyLogin(on: on)),
            ),
            // A problem alert (FR-82): shown in every mode.
            SettingRow.toggle(
              title: l10n.setNotifyExpiring,
              subtitle: l10n.setNotifyExpiringHint,
              switchValue: s.notifyExpiring,
              onChanged: (on) => unawaited(actions.setNotifyExpiring(on: on)),
            ),
          ],
        ),
        KeyedSubtree(
          key: _storageKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SectionHeader(l10n.setSectionStorage),
              _SectionCard(
                children: [
                  SettingRow.info(
                    title: s.hideFromGallery
                        ? l10n.setStorageLocationPrivate
                        : l10n.setStorageLocation,
                    leadingIcon: Icons.folder_outlined,
                  ),
                  HideFromGalleryRows(settings: s),
                  SettingRow.navigation(
                    title: _usageText(l10n, storage),
                    leadingIcon: Icons.pie_chart_outline_rounded,
                    onTap: () => unawaited(_showStorage()),
                  ),
                  SettingRow.navigation(
                    title: l10n.stgManageRow,
                    subtitle: l10n.stgManageRowHint,
                    leadingIcon: Icons.cleaning_services_outlined,
                    onTap: () => unawaited(StoragePage.open(context)),
                  ),
                  _ValueRow(
                    title: l10n.setKeepDownloads,
                    value: s.retentionDays == null
                        ? l10n.setKeepForever
                        : l10n.setKeepAfterDays(s.retentionDays!),
                    onTap: () => unawaited(_editRetention(s)),
                  ),
                ],
              ),
            ],
          ),
        ),
        _SectionHeader(l10n.setSectionBackup),
        const _SectionCard(children: [BackupRows()]),
        _SectionHeader(l10n.setSectionSecurity),
        const _SectionCard(children: [AppLockRow()]),
        _SectionHeader(l10n.setSectionAbout),
        _SectionCard(
          children: [
            SettingRow.info(title: l10n.setVersion(version)),
            ?updateRow,
          ],
        ),
        const SizedBox(height: StorizeSpacing.s24),
      ],
    );
  }

  String _usageText(AppLocalizations l10n, AsyncValue<StorageReport> storage) {
    if (storage.hasError) return l10n.setStorageUnknown;
    final report = storage.value;
    if (report == null) return l10n.setStorageCalculating;
    final used = formatBytes(l10n, report.totalBytes);
    final free = report.freeBytes;
    return free == null
        ? l10n.setStorageUsedOnly(used)
        : l10n.setStorageUsedFree(used, formatBytes(l10n, free));
  }

  Future<void> _pickStoryInterval(AppSettings s) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showIntervalSheet(
      context,
      title: l10n.setStoryInterval,
      options: AppSettings.storyIntervalOptions,
      current: s.storyIntervalMin,
    );
    if (picked == null || picked == s.storyIntervalMin) return;
    await ref.read(settingsActionsProvider).setStoryInterval(picked);
  }

  Future<void> _pickPostInterval(AppSettings s) async {
    final l10n = AppLocalizations.of(context);
    final picked = await showIntervalSheet(
      context,
      title: l10n.setPostInterval,
      options: AppSettings.postIntervalOptions,
      current: s.postIntervalMin,
      oneHourHint: true,
    );
    if (picked == null || picked == s.postIntervalMin) return;
    await ref.read(settingsActionsProvider).setPostInterval(picked);
  }

  Future<void> _pickRequestPace(AppSettings s) async {
    final picked = await showRequestPaceSheet(context, current: s.requestPace);
    if (picked == null || picked == s.requestPace) return;
    await ref.read(settingsActionsProvider).setRequestPace(picked);
  }

  Future<void> _pickNotifyMode(AppSettings s) async {
    final picked = await showNotifyModeSheet(
      context,
      current: s.notificationMode,
    );
    if (picked == null || picked == s.notificationMode) return;
    await ref.read(settingsActionsProvider).setNotificationMode(picked);
  }

  Future<void> _pickSummaryTime(AppSettings s) async {
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: s.summaryTime.hour,
        minute: s.summaryTime.minute,
      ),
    );
    if (picked == null) return;
    final time = SummaryTime(picked.hour, picked.minute);
    if (time == s.summaryTime) return;
    await ref.read(settingsActionsProvider).setSummaryTime(time);
  }

  Future<void> _editRetention(AppSettings s) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => RetentionSheet(current: s.retentionDays),
  );

  Future<void> _showStorage() => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => const StorageSheet(),
  );
}

/// A tonal card (surface-container, radius 20) that groups setting rows.
class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: StorizeSpacing.s12,
      ),
      child: Material(
        color: Theme.of(context).colorScheme.surfaceContainer,
        borderRadius: StorizeRadii.cardRadius,
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title, {this.first = false});

  final String title;
  final bool first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Padding(
        padding: EdgeInsetsDirectional.fromSTEB(
          StorizeSpacing.s20,
          first ? StorizeSpacing.s8 : StorizeSpacing.s24,
          StorizeSpacing.s16,
          StorizeSpacing.s8,
        ),
        child: Text(
          title.toUpperCase(),
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.6,
          ),
        ),
      ),
    );
  }
}

/// The Instagram row: the handle and its health badge; opens S-13. While the
/// login loads it is hidden.
class _AccountRow extends ConsumerWidget {
  const _AccountRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final async = ref.watch(activeAccountProvider);
    if (!async.hasValue) return const SizedBox.shrink();
    final account = async.requireValue;
    final health = accountHealthOf(account);
    final chevron = Directionality.of(context) == TextDirection.rtl
        ? Icons.chevron_left_rounded
        : Icons.chevron_right_rounded;
    final username = account?.username ?? '';
    return ListTile(
      leading: StorizeAvatar(
        initial: username.isEmpty ? null : username[0],
        size: 44,
      ),
      title: Text(
        account == null
            ? l10n.accLogIn
            : l10n.actAccountHandle(account.username),
        style: Theme.of(context).textTheme.bodyLarge,
      ),
      subtitle: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(top: StorizeSpacing.s4),
          child: DotStatusBadge(
            status: badgeStatusOf(health),
            label: health == AccountHealth.notConnected
                ? l10n.accNotConnected
                : null,
          ),
        ),
      ),
      trailing: Icon(chevron),
      onTap: () => unawaited(context.push(Routes.accountPath)),
    );
  }
}

/// A row with the current value and a chevron that opens a picker.
class _ValueRow extends StatelessWidget {
  const _ValueRow({
    required this.title,
    required this.value,
    required this.onTap,
    this.subtitle,
  });

  final String title;
  final String value;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final chevron = Directionality.of(context) == TextDirection.rtl
        ? Icons.chevron_left_rounded
        : Icons.chevron_right_rounded;
    return ListTile(
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 140),
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: StorizeSpacing.s8),
          Icon(chevron),
        ],
      ),
      onTap: onTap,
    );
  }
}
