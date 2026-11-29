import 'package:flutter_test/flutter_test.dart';
import 'package:storize_instagram/page/page_plan.dart';

void main() {
  test('dot-only names are refused (T-072 QA)', () {
    for (final bad in ['.', '..', '...', '', 'a/b', 'a?b', 'a#b', '%2F', 'é']) {
      expect(pageUsernameShape.hasMatch(bad), isFalse, reason: bad);
    }
    for (final ok in ['a', 'zzfake_user', 'zz.fake', '_', '.a', 'a.', '1']) {
      expect(pageUsernameShape.hasMatch(ok), isTrue, reason: ok);
    }
  });
}
