// T-067 (FR-84): the in-page refreshUser reads the profile fields with one
// PolarisProfilePageContentQuery.
import 'package:flutter_test/flutter_test.dart';
import 'package:storize_instagram/mapper/user_mapper.dart';
import 'package:storize_model/storize_model.dart';

import '../direct/support.dart' show nodeOf;
import '../page/support.dart' as p;
import 'rig.dart';

Map<String, Object?> _profile() {
  final body = p.realProfile();
  final user = (body['data']! as Map)['user']! as Map;
  user['full_name'] = 'Fake Name';
  user['biography'] = 'fake bio';
  user['external_url'] = 'https://fake.example.org/me';
  user['profile_pic_url'] = 'https://cdn.example.invalid/s/small.jpg?sig=1';
  user['hd_profile_pic_url_info'] = {
    'url': 'https://cdn.example.invalid/s/hd.jpg?sig=2',
    'width': 1080,
  };
  return body;
}

void main() {
  group('UserMapper', () {
    test('maps the bio, link and the full-size picture', () {
      final u = const UserMapper()
          .profile(
            nodeOf({
              'pk': 'ZZFAKE_u',
              'username': 'zz',
              'biography': 'fake bio',
              'external_url': 'https://fake.example.org',
              'hd_profile_pic_url_info': {
                'url': 'https://cdn.example.invalid/hd',
              },
              'profile_pic_url': 'https://cdn.example.invalid/small',
            }),
          )
          .user;
      expect(u.biography, 'fake bio');
      expect(u.externalUrl, 'https://fake.example.org');
      expect(u.hdProfilePicUrl, 'https://cdn.example.invalid/hd');
      expect(u.avatarUrl, 'https://cdn.example.invalid/small');
    });

    test('a user without the header has no bio; empty link is null', () {
      final bare = const UserMapper()
          .profile(nodeOf({'pk': 'ZZFAKE_u', 'username': 'zz'}))
          .user;
      expect(bare.biography, isNull);
      expect(bare.externalUrl, isNull);
      expect(bare.hdProfilePicUrl, isNull);
      final empty = const UserMapper()
          .profile(
            nodeOf({
              'pk': 'ZZFAKE_u',
              'username': 'zz',
              'biography': '',
              'external_url': '',
              'hd_profile_pic_url_info': {'url': ''},
            }),
          )
          .user;
      expect(empty.biography, '');
      expect(empty.externalUrl, isNull);
      expect(empty.hdProfilePicUrl, isNull);
    });
  });

  group('InPageOps.refreshUser', () {
    test('one profile query by id carries the profile fields', () async {
      final rig = InPageRig(
        handler: (n, v) => n == 'PolarisProfilePageContentQuery'
            ? script(_profile())
            : {'error': 'unavailable:operation_module'},
      );
      final r = await rig.run(rig.platform.refreshUser('user_1', p.fakeUser));
      final user = (r as Ok<RemoteUser>).value;
      expect(user.displayName, 'Fake Name');
      expect(user.biography, 'fake bio');
      expect(user.externalUrl, 'https://fake.example.org/me');
      expect(user.hdProfilePicUrl, contains('hd.jpg'));
      final s = rig.driver.sessions.single;
      expect(s.queries, ['PolarisProfilePageContentQuery']);
      expect(rig.http.requests, isEmpty);
    });

    test('an id that is another account is not found', () async {
      final rig = InPageRig(
        handler: (n, v) => n == 'PolarisProfilePageContentQuery'
            ? script(_profile())
            : {'error': 'unavailable:operation_module'},
      );
      final r = await rig.run(rig.platform.refreshUser('other_id', p.fakeUser));
      expect(r.failureOrNull, isA<TargetNotFound>());
    });
  });
}
