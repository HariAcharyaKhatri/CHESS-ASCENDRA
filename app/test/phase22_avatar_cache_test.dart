import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/local/owner_avatar_version_cache.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _TestApi extends AscendraApiClient {
  String? uid;
  int revision = 0;
  _TestApi(this.uid);
  @override
  String? get authenticatedUserId => uid;
  @override
  int get authRevision => revision;
}

void main() {
  test('avatar version survives account relaunch, never crosses owners, and removal persists zero', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final first = _TestApi('a');
    final cache = OwnerAvatarVersionCache(db, first);
    await cache.rememberConfirmedVersion('user:a', 4);
    expect(first.cachedAvatarVersion, 4);
    expect(await db.getJson(OwnerAvatarVersionCache.storageKey('user:a')), {'version':4});

    final reopened = _TestApi('a');
    final next = OwnerAvatarVersionCache(db, reopened);
    await next.restoreForCurrentOwner('user:a');
    expect(reopened.cachedAvatarVersion, 4);
    expect(reopened.avatarUrlForUser('a', reopened.cachedAvatarVersion), contains('/a/avatar?'));

    final other = _TestApi('b');
    final otherCache = OwnerAvatarVersionCache(db, other);
    await otherCache.restoreForCurrentOwner('user:a');
    await otherCache.rememberConfirmedVersion('user:a', 88);
    expect(other.cachedAvatarVersion, 0);
    await otherCache.rememberConfirmedVersion('user:b', 2);
    expect(other.cachedAvatarVersion, 2);
    expect(await db.getJson(OwnerAvatarVersionCache.storageKey('user:a')), {'version':4});

    // Simulate consecutive confirmed upload/removal; writes must stay ordered.
    await Future.wait([
      next.rememberConfirmedVersion('user:a', 5),
      next.rememberConfirmedVersion('user:a', 0),
    ]);
    final removed = _TestApi('a');
    await OwnerAvatarVersionCache(db, removed).restoreForCurrentOwner('user:a');
    expect(removed.cachedAvatarVersion, 0);
    expect(removed.avatarUrlForUser('a', removed.cachedAvatarVersion), isNull);
    expect(await db.getJson(OwnerAvatarVersionCache.storageKey('user:a')), {'version':0});
    expect(await db.getJson(OwnerAvatarVersionCache.storageKey('user:b')), {'version':2});
  });

  test('restore cannot overwrite a newly confirmed photo or an account switch', () async {
    final db = LocalDriftDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    await db.putJson(OwnerAvatarVersionCache.storageKey('user:a'), {'version':7});
    final api = _TestApi('a');
    final cache = OwnerAvatarVersionCache(db, api);
    final restoring = cache.restoreForCurrentOwner('user:a');
    final uploading = cache.rememberConfirmedVersion('user:a', 8);
    await Future.wait([restoring, uploading]);
    expect(api.cachedAvatarVersion, 8);

    final switched = cache.restoreForCurrentOwner('user:a');
    api.uid = 'b';
    api.revision++;
    api.cachedAvatarVersion = 9;
    await switched;
    expect(api.cachedAvatarVersion, 9);
  });
}
