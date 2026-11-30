import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:storize_app/features/health/health_providers.dart';
import 'package:storize_app/features/logins/logins_page.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/router/routes.dart';
import 'package:storize_app/ui/ui.dart';
import 'package:storize_domain/storize_domain.dart';
import 'package:storize_domain/testing.dart';
import 'package:storize_model/storize_model.dart';

import '../settings/settings_rig.dart';

/// Three logins: the primary works and has used part of its budget, the
/// second is paused by Instagram, the third needs a new login (checkpoint).
Future<List<LoginAccount>> threeLogins(SettingsRig rig) async {
  final a = await rig.addAccount(
    username: 'main_login',
    lastSuccessAt: rigNow.subtract(const Duration(minutes: 5)),
  );
  final b = await rig.addAccount(username: 'second_login');
  final c = await rig.addAccount(username: 'third_login');
  await rig.accounts.setStatus(
    c.id,
    AccountStatus.needsRelogin,
    reason: VerifySession.reasonCheckpoint,
  );
  return [a, b, (await rig.accounts.getById(c.id))!];
}

/// The Health snapshot that matches [logins] (by ID).
HealthSnapshot loginsSnapshot(List<LoginAccount> logins) => HealthSnapshot(
  at: rigNow,
  budget: const HealthBudget(burst: 6, callsPerHour: 60, availableNow: 4),
  schedule: const HealthSchedule(storyIntervalMin: 30, postIntervalMin: 180),
  targets: const [],
  logins: [
    for (var i = 0; i < logins.length; i++)
      HealthLogin(
        id: logins[i].id,
        username: logins[i].username,
        status: logins[i].status,
        statusReason: logins[i].statusReason,
        isPrimary: logins[i].isPrimary,
        lastSuccessAt: i == 0
            ? rigNow.subtract(const Duration(minutes: 5))
            : null,
        budget: HealthBudget(
          burst: 6,
          callsPerHour: 60,
          availableNow: [4, 0, 6][i % 3],
          pausedUntil: i == 1 ? rigNow.add(const Duration(minutes: 42)) : null,
        ),
      ),
  ],
);

/// Pumps [LoginsPage] in a router; the login screen is a stand-in.
Future<GoRouter> pumpLogins(
  WidgetTester tester,
  SettingsRig rig, {
  HealthSnapshot? snapshot,
  Brightness brightness = Brightness.light,
  Size size = const Size(400, 1000),
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: Routes.loginsPath,
    routes: [
      GoRoute(path: Routes.loginsPath, builder: (_, _) => const LoginsPage()),
      GoRoute(
        path: Routes.loginPath,
        builder: (_, _) => const Scaffold(body: Text('S-02 login')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        ...rig.overrides,
        if (snapshot != null)
          healthReadModelProvider.overrideWithValue(
            FakeHealthReadModel(snapshot),
          ),
      ],
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        routerConfig: router,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: brightness == Brightness.light
            ? StorizeTheme.light()
            : StorizeTheme.dark(),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return router;
}
