import 'dart:async';

import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import '../../data/local/app_database.dart';
import '../../data/network/api_client.dart';
import '../models/bot_model.dart';
import '../chess/chess_game_controller.dart';
import '../updates/app_update_service.dart';
import 'game_review_service.dart';
import 'review_variation.dart';
import 'shared_review_client.dart';
import 'stored_review_codec.dart';

typedef PreparedReviewEngine = Stream<GameReviewProgress> Function({
  required String initialFen,
  required List<String> uciMoves,
  required bool isActiveRankedGame,
});

typedef _ReviewKey = (AscendraApiClient, String, int, String, String, String, String);

/// Normal review has one in-flight job per exact owner/auth/game. The result
/// preview and the full review share both its progress and completed report.
class PreparedGameReview extends ChangeNotifier {
  static final Map<_ReviewKey, PreparedGameReview> _sessions = {};
  static const _retention = Duration(minutes: 2);
  final _ReviewKey _key;
  final StoredMatchSummary match;
  final AscendraApiClient api;
  final LocalDriftDatabase database;
  final bool Function() ownerCurrent;
  final String fen;
  final PreparedReviewEngine engine;
  DateTime? _finishedAt;
  int _leases = 0;
  bool _closed = false;
  bool _failed = false;
  bool _fromPreview = false;
  bool _handoffRequested = false;
  Timer? _guard, _releaseTimer;
  StreamSubscription<GameReviewProgress>? _local;
  GameReviewReport? _report;
  bool _full = false;
  bool _freshLocal = false;
  int _done = 0;

  PreparedGameReview._(this._key, this.match, this.api, this.database,
      this.ownerCurrent, this.fen, this.engine);

  GameReviewReport? get report => _report;
  bool get failed => _failed;
  bool get full => _full;
  bool get freshLocal => _freshLocal;
  bool get fromPreview => _fromPreview;
  int get done => _done;
  int get total => match.uciMoves.length;
  bool get _terminal => _report != null || _failed || _closed;
  bool get current {
    try {
      return !_closed && !AppUpdateService.isInActiveGame && ownerCurrent() &&
          api.authRevision == _key.$3 && api.baseUrl == _key.$4;
    } catch (_) {
      return false;
    }
  }

  static PreparedGameReview acquire({
    required StoredMatchSummary match,
    required String owner,
    required AscendraApiClient api,
    required LocalDriftDatabase database,
    required bool Function() ownerCurrent,
    bool preview = false,
    PreparedReviewEngine? engine,
  }) {
    final fen = match.initialFen ?? Chess.initial.fen;
    final key = (api, owner, api.authRevision, api.baseUrl, match.id, fen,
        match.uciMoves.join(' '));
    _sessions.removeWhere((_, session) => session._leases == 0 &&
        (session._closed || session._failed ||
        (session._finishedAt != null && DateTime.now().difference(session._finishedAt!) > _retention)));
    var session = _sessions[key];
    if (session == null || !session.current || session.failed) {
      final created = PreparedGameReview._(key, match, api, database, ownerCurrent, fen,
          engine ?? GameReviewService.analyzeGameStream);
      session = created;
      _sessions[key] = created;
      created._leases++;
      created._fromPreview = preview;
      created._guard = Timer.periodic(const Duration(milliseconds: 250), (_) {
        if (!created.current) created._cancel();
      });
      unawaited(created._load());
    } else {
      session._releaseTimer?.cancel();
      session._handoffRequested = false;
      session._leases++;
      session._fromPreview = session._fromPreview || preview;
    }
    // Retain a small number of completed in-memory reports, not arbitrary games.
    if (_sessions.length > 8) {
      final evictable = _sessions.entries.where((e) => e.value._leases == 0 && e.value._terminal).toList();
      for (final entry in evictable) {
        if (_sessions.length <= 8) break;
        _sessions.remove(entry.key);
      }
    }
    return session;
  }

  /// Reserve only an explicit navigation from the result dialog to review.
  /// Closing the dialog without opening review must stop unfinished work now.
  static void reserveHandoff({
    required StoredMatchSummary match,
    required String owner,
    required AscendraApiClient api,
  }) {
    final key = (api, owner, api.authRevision, api.baseUrl, match.id,
        match.initialFen ?? Chess.initial.fen, match.uciMoves.join(' '));
    final session = _sessions[key];
    if (session != null && session.current && !session._terminal) {
      session._handoffRequested = true;
    }
  }

  void release() {
    if (_leases > 0) _leases--;
    if (_leases != 0) return;
    if (_terminal) {
      if ((_failed || _closed) && identical(_sessions[_key], this)) _sessions.remove(_key);
      return;
    }
    if (!_handoffRequested || !current) {
      _cancel();
      return;
    }
    // Only an explicit Review tap may bridge dialog pop and route mount.
    _handoffRequested = false;
    _releaseTimer?.cancel();
    _releaseTimer = Timer(const Duration(milliseconds: 800), () {
      if (_leases == 0 && !_terminal) _cancel();
    });
  }

  void _cancel() {
    if (_terminal) return;
    _closed = true;
    _failed = true;
    _guard?.cancel();
    _releaseTimer?.cancel();
    unawaited(_local?.cancel() ?? Future<void>.value());
    if (identical(_sessions[_key], this)) _sessions.remove(_key);
    notifyListeners();
  }

  void _progress(int done, int total) {
    if (!current || _terminal || total != this.total || done < 0 || done > total) return;
    if (done <= _done) return;
    _done = done;
    notifyListeners();
  }

  void _finish(GameReviewReport report, {bool full = false, bool freshLocal = false}) {
    if (!current || _terminal) return;
    _report = report;
    _finishedAt = DateTime.now();
    _full = full;
    _freshLocal = freshLocal;
    _done = total;
    _guard?.cancel();
    _releaseTimer?.cancel();
    unawaited(_local?.cancel() ?? Future<void>.value());
    notifyListeners();
  }

  Future<void> _load() async {
    try {
      final timeline = ChessGameController(initialFen: fen, allowUndo: false, allowHints: false);
      final opening = GameReviewService.identifyOpening(match.uciMoves);
      for (final uci in match.uciMoves) {
        if (!timeline.playUci(uci)) throw const FormatException('Invalid recorded game');
      }
      GameReviewReport? decode(Map raw) {
        if (raw['initialFen'] != null && raw['initialFen'] != fen) return null;
        if (raw['classificationFormulaVersion'] != GameReviewService.classificationFormulaVersion &&
            !(raw['verificationStatus'] == 'verified' &&
              raw['executionEnv'] == 'server_stockfish_v1' &&
              raw['classificationFormulaVersion'] == 'ascendra-shared-v2')) {
          return null;
        }
        return decodeStoredGameReview(raw, initialFen: fen, game: timeline,
            expectedPlyCount: total, openingPreview: opening);
      }
      final uid = api.authenticatedUserId;
      final cacheAllowed = uid == null ? _key.$2 == 'guest' : _key.$2 == 'user:$uid';
      final cacheKey = 'game-review-v4:${uid ?? 'guest'}:${match.id}';
      final online = match.isVerifiedServer && match.mode.toLowerCase().contains('online') &&
          uid != null && _key.$2 == 'user:$uid';
      Future<({GameReviewReport report, bool full})?> readCache() async {
        if (!cacheAllowed) return null;
        try {
          for (final suffix in [':full', '']) {
            final raw = await database.getJson('$cacheKey$suffix');
            if (!current) return null;
            if (raw == null || raw['initialFen'] != fen) continue;
            final report = decode(raw);
            if (report != null && (suffix.isEmpty || report.analysisSource.contains('deeper'))) {
              return (report: report, full: suffix.isNotEmpty || report.analysisSource.contains('deeper'));
            }
          }
        } catch (_) {}
        return null;
      }
      final cachedFuture = readCache().timeout(const Duration(seconds: 2), onTimeout: () => null);
      // A ready verified shared report wins. Do not wait tens of seconds for
      // a server queue before starting local Stockfish when it isn't ready.
      Future<({GameReviewReport report, bool full})?> readyShared() async {
        if (!online) return null;
        try {
          final token = await api.loadToken();
          if (!current || token == null || token.isEmpty) return null;
          final response = await api.getJson('/matches/${match.id}/review', timeout: const Duration(seconds: 2));
          if (!current) return null;
          for (final value in [response['full'], response['preferred'], response['normal']]) {
            if (value is! Map || value['matchId'] != match.id ||
                value['verificationStatus'] != 'verified' ||
                value['provenance'] != 'server_worker' ||
                value['completionStatus'] != 'completed' ||
                value['executionEnv'] != 'server_stockfish_v1') {
              continue;
            }
            final report = decode(value);
            if (report != null) {
              final full = value['analysisLevel'] == 'full';
              if (cacheAllowed) {
                unawaited(database.putJson('$cacheKey${full ? ':full' : ''}',
                    {...Map<String, dynamic>.from(value), 'initialFen': fen}).catchError((_) {}));
              }
              return (report: report, full: full);
            }
          }
        } catch (_) {}
        return null;
      }
      final ready = await readyShared();
      if (!current || _terminal) return;
      if (ready != null) {
        _finish(ready.report, full: ready.full);
        return;
      }
      final cached = await cachedFuture;
      if (!current || _terminal) return;
      if (cached != null) {
        _finish(cached.report, full: cached.full);
        return;
      }
      var workers = online ? 2 : 1;
      void workerDone() {
        workers--;
        if (workers == 0 && !_terminal && current) {
          _failed = true;
          _guard?.cancel();
          notifyListeners();
        }
      }
      if (online) {
        // Remote work and on-device work race; the first complete, validated
        // report wins, and local queries stop if the server wins.
        unawaited(() async {
          try {
            final token = await api.loadToken();
            if (token == null || token.isEmpty || !current || _terminal) return;
            final shared = await requestSharedReview(api, match.id,
                isCurrent: () => current && !_terminal,
                maxWait: const Duration(seconds: 12), onProgress: _progress);
            if (shared != null && current && !_terminal) {
              final report = decode(shared);
              if (report != null) {
                _finish(report);
                if (cacheAllowed) {
                  unawaited(database.putJson(cacheKey, {...shared, 'initialFen': fen}).catchError((_) {}));
                }
              }
            }
          } catch (_) {
            // Local engine remains available.
          } finally { workerDone(); }
        }());
      }
      try {
        _local = engine(initialFen: fen,
          uciMoves: match.uciMoves, isActiveRankedGame: false).listen((event) {
          if (!current || _terminal) return;
          final report = event.report;
          if (report == null) {
            _progress(event.done, event.total);
            return;
          }
          if (report.moves.length != total || report.moves.asMap().entries.any(
              (e) => e.value.uci != match.uciMoves[e.key])) {
            return;
          }
          _finish(report, freshLocal: true);
          if (cacheAllowed && report.analysisSource != GameReviewService.dartFallbackSource) {
            unawaited(database.putJson(cacheKey, {
              'initialFen': fen, 'openingName': report.openingName,
              'source': report.analysisSource, 'accuracyFormulaVersion': report.accuracyVersion,
              'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
              'whiteAccuracy': report.whiteAccuracy, 'blackAccuracy': report.blackAccuracy,
              'positions': report.moves.map((m) => {
                'ply': m.ply, 'playedUci': m.uci, 'side': m.playedBy == Side.white ? 'w' : 'b',
                'evalBeforeCp': m.evalBeforeCp, 'evalAfterCp': m.evalAfterCp,
                'classification': m.quality.name, 'accuracy': m.moveAccuracy, 'depth': m.actualDepth,
                if (m.accuracyInput != null) 'accuracyInput': m.accuracyInput!.toJson(),
                'bestUci': m.bestAlternativeUci, 'bestSan': m.bestAlternativeSan,
                'pvSan': m.principalVariationSan, 'explanation': m.explanation,
                'alternatives': ReviewVariation.alternativesPayload(m),
              }).toList(),
            }).catchError((_) {}));
          }
        }, onError: (Object _) => workerDone(), onDone: workerDone, cancelOnError: true);
      } catch (_) { workerDone(); }
    } catch (_) {
      if (!_terminal && current) {
        _failed = true;
        _guard?.cancel();
        notifyListeners();
      }
    }
  }
}
