import 'dart:async';
import 'dart:math';

import 'package:dartchess/dartchess.dart';

import '../../data/network/api_client.dart';
import 'game_review_service.dart';
import 'review_variation.dart';
import 'review_lease.dart';
import 'shared_review_client.dart';

typedef BackgroundReviewEngine = Stream<GameReviewProgress> Function({
  required String initialFen,
  required List<String> uciMoves,
  required bool isActiveRankedGame,
});

/// Foreground-idle only. One job per pass, with identity and lease checks at
/// every async boundary. Cancelled jobs release only their matching lease,
/// or expire naturally if the account changed.
class BackgroundReviewWorker {
  BackgroundReviewWorker({
    required this.api,
    required this.isAllowed,
    BackgroundReviewEngine? engine,
    this.pollInterval = const Duration(seconds: 30),
  }) : engine = engine ?? GameReviewService.analyzeGameStream,
       _useShared = engine == null;

  final AscendraApiClient api;
  final bool Function() isAllowed;
  final BackgroundReviewEngine engine;
  final bool _useShared;
  final Duration pollInterval;
  Timer? _poll;
  Timer? _guard;
  StreamIterator<GameReviewProgress>? _iterator;
  bool _running = false;
  bool _disposed = false;
  bool _foreground = true;
  int _generation = 0;
  final Stopwatch _elapsed = Stopwatch()..start();
  Duration _nextPoll = Duration.zero;
  final Map<String, Duration> _retryAfter = {};
  int? _retryRevision;
  String? _retryBase;
  static const _retryDelay = Duration(minutes: 2);
  static const _maxExcluded = 100;

  void start() {
    if (_disposed || _poll != null) return;
    _poll = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_elapsed.elapsed >= _nextPoll) unawaited(runOnce());
    });
  }

  void setForeground(bool value) {
    _foreground = value;
    if (!value) interrupt();
  }

  void interrupt() {
    _generation++;
    final iterator = _iterator;
    if (iterator != null) unawaited(iterator.cancel());
  }

  void dispose() {
    _disposed = true;
    _poll?.cancel();
    _guard?.cancel();
    interrupt();
  }

  bool get _idle => !_disposed && _foreground && isAllowed();

  Future<bool> runOnce() async {
    if (_running || !_idle) return false;
    _running = true;
    _nextPoll = _elapsed.elapsed + pollInterval;
    final generation = _generation;
    final revision = api.authRevision;
    final base = api.baseUrl;
    String? token, owner, leaseJobId, leaseWorkerId, attemptedJobId;
    bool leaseBudgetExpired = false;
    bool completed = false;
    bool sameAuth() => api.isCurrentAuth(token, revision) && api.baseUrl == base &&
        api.authenticatedUserId == owner && token != null && owner != null;
    try {
      token = await api.loadToken();
      owner = api.authenticatedUserId;
      bool current() => _idle && generation == _generation &&
          sameAuth();
      if (token == null || token.isEmpty || owner == null || !current()) return false;
      _guard = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!current()) interrupt();
      });
      if (_retryRevision != revision || _retryBase != base) {
        _retryAfter.clear();
        _retryRevision = revision;
        _retryBase = base;
      }
      _retryAfter.removeWhere((_, deadline) => deadline <= _elapsed.elapsed);
      final exclude = _retryAfter.keys.take(_maxExcluded).join(',');
      final pending = await api.getJson('/reviews/jobs/pending?limit=20&analysisLevel=normal&formulaVersion=${GameReviewService.accuracyFormulaVersion}'
          '${exclude.isEmpty ? "" : "&exclude=${Uri.encodeQueryComponent(exclude)}"}');
      if (!current()) return false;
      final jobs = pending['jobs'];
      if (jobs is! List) return false;
      final job = jobs.whereType<Map>().where((j) =>
          j['analysisLevel'] == 'normal' && j['requestedByUserId'] == owner &&
          j['id'] is String && !_retryAfter.containsKey(j['id']) &&
          j['match'] is Map && (j['match'] as Map)['status'] == 'completed').firstOrNull;
      if (job == null) return false;
      final match = job['match'] as Map;
      final id = job['id'];
      if (id is String) attemptedJobId = id;
      final matchId = job['matchId'];
      final hash = job['pgnHash'];
      final fen = match['initialFen'];
      final moves = match['uciMoves'];
      if (id is! String || matchId is! String || match['id'] != matchId ||
          hash is! String || hash.length < 32 || fen is! String ||
          moves is! List || moves.isEmpty || moves.any((m) => m is! String)) { return false; }
      final ucis = List<String>.from(moves);
      GameReviewService.validateReviewReplay(fen, ucis);
      if (!current()) return false;
      if (_useShared) {
        final shared = await requestSharedReview(api, matchId, isCurrent: current);
        if (!current()) return false;
        if (shared != null) {
          completed = true;
          return true; // Both participant jobs now complete.
        }
      }
      final workerId = 'android_bg_${DateTime.now().microsecondsSinceEpoch}_${Random.secure().nextInt(1 << 31)}';
      const requestedLeaseMs = 600000;
      final claimWatch = Stopwatch()..start();
      final response = await api.postJson('/reviews/jobs/$id/claim', {
        'workerIdentity': workerId, 'leaseMs': requestedLeaseMs,
      });
      final claimed = response['job'];
      if (claimed is! Map || claimed['status'] != 'PROCESSING' ||
          claimed['workerIdentity'] != workerId || claimed['id'] != id ||
          claimed['pgnHash'] != hash) { return false; }
      leaseJobId = id;
      leaseWorkerId = workerId;
      final budget = reviewLeaseBudgetMs(requestedLeaseMs,
          response['serverTimestampMs'], claimed['leaseExpiresAt']);
      bool leaseValid() {
        final valid = claimWatch.elapsedMilliseconds + 35000 < budget;
        if (!valid) leaseBudgetExpired = true;
        return valid;
      }
      if (!current()) return false;
      if (!leaseValid()) return false;
      // Stop as soon as this lease can no longer safely cover an HTTP submit.
      _guard?.cancel();
      _guard = Timer.periodic(const Duration(milliseconds: 100), (_) {
        if (!current() || !leaseValid()) interrupt();
      });
      final iterator = StreamIterator(engine(initialFen: fen, uciMoves: ucis, isActiveRankedGame: false));
      _iterator = iterator;
      GameReviewReport? report;
      while (current() && leaseValid() && await iterator.moveNext()) {
        if (!current() || !leaseValid()) break;
        report = iterator.current.report;
        if (report != null) break;
      }
      await iterator.cancel();
      _iterator = null;
      if (!current() || !leaseValid() || report == null || report.moves.length != ucis.length) return false;
      // No duplicate submission if another foreground review has already completed.
      final existing = await api.getJson('/matches/$matchId/review');
      if (!current() || !leaseValid()) return false;
      if (existing['normal'] is Map && (existing['normal'] as Map)['accuracyFormulaVersion'] == GameReviewService.accuracyFormulaVersion) { completed = true; return true; }
      await api.postJson('/matches/$matchId/review/submit', reviewPayload(report, fen, ucis, hash));
      completed = true;
      return current();
    } catch (_) {
      return false; // Never surface a background failure over an active game.
    } finally {
      _guard?.cancel();
      _guard = null;
      await _iterator?.cancel();
      _iterator = null;
      if (!completed && leaseJobId != null && leaseWorkerId != null && sameAuth()) {
        // Matching server lease identity makes cancellation safe even if another
        // client raced us. No new account credentials are ever used to release it.
        try {
          await api.postJson('/reviews/jobs/$leaseJobId/fail', {
            'reason': generation != _generation || !_idle || leaseBudgetExpired ? 'CANCELLED' : 'Review could not complete',
            'workerIdentity': leaseWorkerId,
            'cancelled': generation != _generation || !_idle || leaseBudgetExpired,
          });
        } catch (_) {}
      }
      // A per-job failure must not monopolize subsequent polling passes,
      // but an intentional foreground/game/account cancellation is not a failure.
      if (!completed && attemptedJobId != null && sameAuth() &&
          (leaseBudgetExpired || (_idle && generation == _generation))) {
        _retryAfter[attemptedJobId] = _elapsed.elapsed + _retryDelay;
        if (_retryAfter.length > _maxExcluded) {
          _retryAfter.remove(_retryAfter.keys.first);
        }
      }
      _running = false;
    }
  }

  static Map<String, dynamic> reviewPayload(GameReviewReport report, String fen, List<String> moves, String hash) {
    final fields = fen.split(' ');
    final initialMove = int.parse(fields[5]);
    final blackStarts = fields[1] == 'b';
    final stockfish = report.analysisSource.toLowerCase().contains('stockfish');
    final depths = report.moves.map((m) => m.actualDepth).whereType<int>().toList()..sort();
    return {
      'pgnHash': hash, 'analysisLevel': 'normal',
      'engineName': stockfish ? 'Stockfish Light' : 'Hybrid Local Dart',
      'engineVersion': stockfish ? 'multistockfish-light' : 'depth3-qsearch',
      'accuracyFormulaVersion': report.accuracyVersion,
      'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
      'wdlModelVersion': GameReviewService.wdlModelVersion,
      'executionEnv': 'android_on_device',
      if (depths.isNotEmpty) 'actualMinDepth': depths.first,
      if (depths.isNotEmpty) 'actualMaxDepth': depths.last,
      if (depths.isNotEmpty) 'actualAvgDepth': depths.reduce((a, b) => a + b) / depths.length,
      'whiteAccuracy': report.whiteAccuracy, 'blackAccuracy': report.blackAccuracy,
      'openingName': report.openingName, 'ecoCode': GameReviewService.identifyEcoCode(moves),
      'positions': report.moves.map((m) {
        final wdl = GameReviewService.computeWdlPercentages(m.evalAfterCp);
        return {
          'ply': m.ply, 'moveNumber': initialMove + ((m.ply - 1 + (blackStarts ? 1 : 0)) ~/ 2),
          'side': m.playedBy == Side.white ? 'w' : 'b', 'playedUci': m.uci, 'playedSan': m.san,
          if (m.bestAlternativeUci != null) 'bestUci': m.bestAlternativeUci,
          if (m.bestAlternativeSan != null) 'bestSan': m.bestAlternativeSan,
          'evalBeforeCp': m.evalBeforeCp.clamp(-30000, 30000), 'evalAfterCp': m.evalAfterCp.clamp(-30000, 30000),
          'pvSan': m.principalVariationSan.take(12).toList(),
          'alternatives': ReviewVariation.alternativesPayload(m),
          'wdl': {'white': wdl.white, 'draw': wdl.draw, 'black': wdl.black},
          'classification': m.quality.name,
          if (m.actualDepth != null) 'depth': m.actualDepth,
          if (m.moveAccuracy != null) 'accuracy': m.moveAccuracy,
          if (m.accuracyInput != null) 'accuracyInput': m.accuracyInput!.toJson(),
          'isCritical': m.quality == MoveQuality.brilliant || m.quality == MoveQuality.blunder ||
              m.quality == MoveQuality.missedOpportunity,
        };
      }).toList(),
    };
  }
}
