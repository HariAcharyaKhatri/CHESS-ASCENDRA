import '../network/api_client.dart';
import 'app_database.dart';

/// Cache only the last confirmed public photo version, not photo bytes or URLs.
/// A zero version is a confirmed removal. All keys and reads are account scoped.
class OwnerAvatarVersionCache {
  final LocalDriftDatabase database;
  final AscendraApiClient api;
  int _generation = 0;
  Future<void> _writes = Future.value();

  OwnerAvatarVersionCache(this.database, this.api);

  static String storageKey(String owner) => 'profile_avatar_version:$owner';

  bool _isCurrentOwner(String owner) {
    final uid = api.authenticatedUserId;
    return uid != null && owner == 'user:$uid';
  }

  Future<void> restoreForCurrentOwner(String owner) async {
    if (!_isCurrentOwner(owner)) return;
    final revision = api.authRevision;
    final generation = ++_generation;
    try {
      await _writes;
      final saved = await database.getJson(storageKey(owner));
      if (generation != _generation || revision != api.authRevision ||
          !_isCurrentOwner(owner)) {
        return;
      }
      final version = saved?['version'];
      if (version is int && version >= 0) api.cachedAvatarVersion = version;
    } catch (_) {
      // The normal profile refresh and visible piece fallback remain usable.
    }
  }

  /// Call only for an authenticated upload/removal or a server profile DTO.
  Future<void> rememberConfirmedVersion(String owner, int version) {
    if (!_isCurrentOwner(owner) || version < 0) return Future.value();
    ++_generation;
    api.cachedAvatarVersion = version;
    // Serialize writes so a slow upload cache write cannot resurrect a photo
    // after a later removal. A confirmed old-owner write stays in its key.
    _writes = _writes.then((_) async {
      try {
        await database.putJson(storageKey(owner), {'version': version});
      } catch (_) {}
    });
    return _writes;
  }
}
