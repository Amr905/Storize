import 'package:flutter_test/flutter_test.dart';
import 'package:storize_app/core/check_now_message.dart';
import 'package:storize_app/features/library/library_services.dart';
import 'package:storize_app/l10n/app_localizations.dart';
import 'package:storize_app/l10n/app_localizations_en.dart';

void main() {
  final AppLocalizations l10n = AppLocalizationsEn();
  String m(CheckNowResult r) => checkNowMessage(l10n, r);

  test('texts of every outcome', () {
    expect(m(const CheckNowResult()), 'Nothing new');
    expect(m(const CheckNowResult(newItems: 1)), '1 new item saved');
    expect(m(const CheckNowResult(newItems: 4)), '4 new items saved');
    expect(
      m(const CheckNowResult(newItems: 3, failedAccounts: 1)),
      "3 new items saved. 1 account couldn't be checked",
    );
    expect(
      m(const CheckNowResult(issue: CheckNowIssue.busy, failed: true)),
      'A check is already running.',
    );
    expect(
      m(
        const CheckNowResult(
          issue: CheckNowIssue.rateLimited,
          retryMinutes: 8,
          failed: true,
        ),
      ),
      'Instagram limit reached. Try again in about 8 min.',
    );
    expect(
      m(const CheckNowResult(issue: CheckNowIssue.sessionInvalid)),
      contains('login'),
    );
    expect(
      m(const CheckNowResult(issue: CheckNowIssue.offline)),
      startsWith('No connection'),
    );
    expect(m(const CheckNowResult(failed: true)), 'The check could not run.');
  });
}
