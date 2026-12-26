import '../../data/local/app_database.dart';
import '../../data/network/api_client.dart';
import '../models/bot_model.dart';

/// Replays persisted completions; the server is the only rating authority.
class AiResultOutbox {
  final LocalDriftDatabase database;
  final Set<String> _runningOwners = {};
  AiResultOutbox(this.database);

  Future<bool> flush({
    required String owner,
    required bool Function() canSend,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) send,
    required void Function(StoredMatchSummary) onUpdated,
  }) async {
    if (!owner.startsWith('user:') || !canSend() || !_runningOwners.add(owner)) return false;
    var changed = false;
    try {
      // Re-read after each successful batch, so a newly queued game while a
      // request was in flight cannot be stranded by the single-flight guard.
      while (canSend()) {
        final pending = await database.pendingAiResults(owner);
        if (pending.isEmpty) break;
        for (final row in pending) {
          if (!canSend()) return changed;
          StoredMatchSummary updated;
          try {
            final response = await send(row.payload);
            final match = response['match'];
            final id = match is Map ? match['id']?.toString() : null;
            final scope = match is Map ? match['ratingScope']?.toString() : null;
            if (id == null || id.isEmpty || !['ai_competitive', 'unrated'].contains(scope)) {
              return changed; // ambiguous response, retain key and replay
            }
            // Persist even if login switched while this accepted request was in
            // flight: it belongs to the captured owner, never the new account.
            final rawDelta = response['humanRatingDelta'] ??
                (match is Map ? match[row.payload['playerColor'] == 'white' ? 'ratingDeltaWhite' : 'ratingDeltaBlack'] : null);
            final delta = scope == 'ai_competitive' && rawDelta is num && rawDelta.isFinite
                ? rawDelta.toDouble() : null;
            updated = await database.finishAiResult(owner, row.summary,
              status: scope == 'ai_competitive' ? 'confirmed' : 'unrated', serverId: id, ratingDelta: delta);
          } on ApiException catch (error) {
            if (![400, 404, 409, 422].contains(error.statusCode) &&
                error.code != 'AI_WIN_NOT_VERIFIABLE') { return changed; }
            updated = await database.finishAiResult(owner, row.summary, status: 'rejected');
          } catch (_) {
            // Offline, timeout, malformed response, transient server/DB issue:
            // retain the exact same payload/key and retry on next connectivity.
            return changed;
          }
          changed = true;
          // The caller owns the account/UI guard independently of send authorization.
          onUpdated(updated);
        }
      }
    } finally {
      _runningOwners.remove(owner);
    }
    return changed;
  }
}
