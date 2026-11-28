import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_app/l10n/app_localizations.dart';

/// The snackbar text of a finished "Check now" run, the same on every screen.
String checkNowMessage(AppLocalizations l10n, CheckNowResult result) {
  switch (result.issue) {
    case CheckNowIssue.busy:
      return l10n.tgtCheckBusy;
    case CheckNowIssue.rateLimited:
      return l10n.tgtCheckRateLimited(result.retryMinutes ?? 1);
    case CheckNowIssue.sessionInvalid:
      return l10n.tgtCheckSession;
    case CheckNowIssue.offline:
      return l10n.tgtCheckOffline;
    case null:
      break;
  }
  if (result.failed) return l10n.tgtCheckFailed;
  if (result.failedAccounts > 0) {
    return l10n.tgtCheckPartial(result.newItems, result.failedAccounts);
  }
  return l10n.tgtCheckSaved(result.newItems);
}
