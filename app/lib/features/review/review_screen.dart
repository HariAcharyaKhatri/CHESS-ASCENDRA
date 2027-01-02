import 'dart:async';
import 'package:dartchess/dartchess.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/analysis/game_review_service.dart';
import '../../domain/analysis/review_insights.dart';
import '../../domain/analysis/review_variation.dart';
import '../../domain/analysis/shared_review_client.dart';
import '../../domain/analysis/stored_review_codec.dart';
import '../../domain/analysis/prepared_game_review.dart';
import '../../domain/updates/app_update_service.dart';
import '../../domain/chess/chess_game_controller.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/models/game_history_entry.dart';
import '../../shared/widgets/chess_board_widget.dart';
import '../../shared/widgets/move_strip_widget.dart';
import '../../state/app_state.dart';
import '../history/game_history_body.dart';

class _ReviewPalette {
  final bool dark;
  const _ReviewPalette(this.dark);
  factory _ReviewPalette.of(BuildContext context) =>
      _ReviewPalette(Theme.of(context).brightness == Brightness.dark);
  Color get bg => dark ? const Color(0xFF0F171C) : const Color(0xFFF2F5F3);
  Color get panel => dark ? const Color(0xFF1A272C) : Colors.white;
  Color get inset => dark ? const Color(0xFF121F24) : const Color(0xFFE8EFEB);
  Color get border => dark ? const Color(0xFF2D4144) : const Color(0xFFD1DFD7);
  Color get text => dark ? const Color(0xFFF1F5EF) : const Color(0xFF1D2C25);
  Color get muted => dark ? const Color(0xFFA6B8B3) : const Color(0xFF526760);
  Color get accent => dark ? const Color(0xFF6ED2A7) : const Color(0xFF147A52);
  Color get action => dark ? const Color(0xFF79D5A7) : const Color(0xFF19764B);
  Color get onAction => dark ? const Color(0xFF0B251B) : Colors.white;
}

typedef ReviewStreamFactory = Stream<GameReviewProgress> Function({
  required String initialFen,
  required List<String> uciMoves,
  required bool isActiveRankedGame,
});

class GameHistoryScreen extends StatelessWidget {
  const GameHistoryScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Game History')),
    body: GameHistoryBody(onReview: (entry) => Navigator.push(context,
      MaterialPageRoute(builder: (_) => GameReviewScreen(match: entry.match, playerSide: entry.playerSide)))),
  );
}

class GameReviewScreen extends ConsumerStatefulWidget {
  final StoredMatchSummary match;
  final GameReviewReport? precomputedReport;
  final ReviewStreamFactory? reviewStreamFactory;
  final Side? playerSide;

  const GameReviewScreen({
    super.key,
    required this.match,
    this.precomputedReport,
    this.reviewStreamFactory,
    this.playerSide,
  });

  @override
  ConsumerState<GameReviewScreen> createState() => _GameReviewScreenState();
}

class _GameReviewScreenState extends ConsumerState<GameReviewScreen> {
  late final ChessGameController _timeline;
  late final String _openingPreview;
  late final Side? _playerSide;
  late final String _reviewOwner;
  late bool _flipped;

  Side? _resolvePlayerSide() {
    if (widget.playerSide != null) return widget.playerSide!;
    final match = widget.match;
    final savedColor = match.playerColor?.trim().toLowerCase();
    if (savedColor == 'white') return Side.white;
    if (savedColor == 'black') return Side.black;
    final app = ref.read(appStateProvider);
    String normalized(String value) => value.trim().toLowerCase();
    final names = {normalized(app.username), normalized(app.displayName)}..remove('');
    final white = normalized(match.whiteName);
    final black = normalized(match.blackName);
    if (names.contains(white) != names.contains(black)) {
      return names.contains(white) ? Side.white : Side.black;
    }
    final bot = match.botId == null ? null : ref.read(bootstrapProvider).config.botById(match.botId!);
    if (bot != null) {
      final king = normalized(bot.kingName);
      if ((white == king) != (black == king)) return white == king ? Side.black : Side.white;
    }
    // A decisive relative outcome and absolute PGN result identify legacy AI aliases.
    if (match.result == 'win' || match.result == 'loss') {
      final result = _absoluteGameResult(match);
      if (result == '1-0' || result == '0-1') {
        final winner = result == '1-0' ? Side.white : Side.black;
        return match.result == 'win' ? winner : winner.opposite;
      }
    }
    // No reliable identity in a legacy or pass-and-play record; use neutral
    // orientation and open the first played move without labeling a side as the user.
    return null;
  }

  static String? _absoluteGameResult(StoredMatchSummary match) {
    final result = switch (match.result) {
      '1-0' || 'white_win' => '1-0',
      '0-1' || 'black_win' => '0-1',
      '1/2-1/2' || 'draw' => '1/2-1/2',
      _ => null,
    };
    if (result != null) return result;
    final header = RegExp(r'\[Result\s+"(1-0|0-1|1/2-1/2)"\]').firstMatch(match.pgn);
    return header?.group(1);
  }

  int get _firstOwnMove {
    if (_playerSide == null) return 0;
    final index = _report?.moves.indexWhere((move) => move.playedBy == _playerSide) ??
        _timeline.moves.indexWhere((move) => move.movedBy == _playerSide);
    return index < 0 ? 0 : index;
  }

  GameReviewReport? _report;
  StreamSubscription<GameReviewProgress>? _reviewSub;
  int _progressDone = 0;
  int _progressTotal = 0;
  String? _error;
  int _cursor = -1; // -1 = initial position
  bool _showSummary = true;
  bool _requestedFull = false;
  bool _completedFull = false;
  PreparedGameReview? _prepared;
  bool _navigatedWhileLoading = false;
  ReviewBookmark? _resumeBookmark;
  TurningPoint? _turningPoint;
  ReviewVariation? _variation;
  int _variationPly = 0; // zero = analyzed root, distinct from the main game cursor
  final ScrollController _reviewScroll = ScrollController();
  Side? _filterSide;
  MoveQuality? _filterQuality;
  List<int> _filterIndices = const [];
  bool get _analysisBlocked => AppUpdateService.isInActiveGame;

  void _persistBookmarkIfMainline(int cursor) {
    final report = _report;
    if (report == null || cursor < 0 || cursor >= report.moves.length) return;
    if (cursor >= report.moves.length - 1) {
      _resumeBookmark = null;
      unawaited(ReviewBookmarkStore.clear(_reviewOwner, widget.match.id));
      return;
    }
    final move = report.moves[cursor];
    final moveNum = _timeline.initialFullmoveNumber +
        ((cursor + (_timeline.initialSideToMove == Side.black ? 1 : 0)) ~/ 2);
    final bm = ReviewBookmark(
      ownerKey: _reviewOwner,
      matchId: widget.match.id,
      cursor: cursor,
      moveLabel: ReviewBookmark.formatMoveLabel(moveNum, move.playedBy, move.san),
      flipped: _flipped,
      totalPlies: report.moves.length,
      accuracyVersion: report.accuracyVersion,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    _resumeBookmark = bm;
    unawaited(ReviewBookmarkStore.save(bm));
  }

  void _setMainCursor(int cursor, {bool openReview = true, bool keepFilter = false, bool restart = false, bool? flipped}) {
    final last = (_report?.moves.length ?? _timeline.moves.length) - 1;
    if (_report == null) _navigatedWhileLoading = true;
    final clamped = cursor.clamp(-1, last);
    setState(() {
      _cursor = clamped;
      if (flipped != null) _flipped = flipped;
      if (openReview) _showSummary = false;
      _variation = null;
      _variationPly = 0;
      if (!keepFilter) {
        _filterSide = null;
        _filterQuality = null;
        _filterIndices = const [];
      }
      if (restart) _resumeBookmark = null;
    });
    if (restart || (openReview && clamped < 0)) {
      unawaited(ReviewBookmarkStore.clear(_reviewOwner, widget.match.id));
    } else if (openReview && clamped >= 0 && _report != null) {
      _persistBookmarkIfMainline(clamped);
    }
  }

  void _openQuality(Side side, MoveQuality quality) {
    final moves = _report?.moves;
    if (moves == null) return;
    final indices = <int>[
      for (int i = 0; i < moves.length; i++)
        if (moves[i].playedBy == side && moves[i].quality == quality) i,
    ];
    if (indices.isEmpty) return;
    setState(() {
      _filterSide = side;
      _filterQuality = quality;
      _filterIndices = indices;
      _cursor = indices.first;
      _showSummary = false;
      _variation = null;
      _variationPly = 0;
    });
  }

  void _showReviewSummary({bool clearBookmark = false}) {
    setState(() {
      _showSummary = true;
      _navigatedWhileLoading = false;
      _variation = null;
      _variationPly = 0;
      _filterSide = null;
      _filterQuality = null;
      _filterIndices = const [];
      if (clearBookmark) _resumeBookmark = null;
    });
    if (clearBookmark) {
      unawaited(ReviewBookmarkStore.clear(_reviewOwner, widget.match.id));
    }
  }

  void _openVariation(ReviewVariation line) {
    setState(() {
      _variation = line;
      _variationPly = 1;
    });
  }

  Widget _savedLines(AnalyzedMove move) {
    final lines = ReviewVariation.fromMove(move);
    final palette = _ReviewPalette.of(context);
    if (lines.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
        child: Text('No saved lines for this move.', style: TextStyle(fontSize: 12, color: palette.muted)),
      );
    }
    return Container(
      decoration: BoxDecoration(color: palette.panel, borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(children: [
              Expanded(child: Text('SAVED VARIATIONS', style: TextStyle(
                color: palette.muted, letterSpacing: 0.9, fontSize: 10, fontWeight: FontWeight.w800))),
              Text('White evaluation', style: TextStyle(fontSize: 10, color: palette.muted)),
            ])),
          for (int i = 0; i < lines.length; i++) ...[
            Divider(height: 1, color: palette.border),
            Builder(builder: (context) {
              final line = lines[i];
              final selected = _variation?.ucis.join(' ') == line.ucis.join(' ');
              final hasScore = line.evalWhiteCp != null || line.mateInWhite != null;
              final isPlayedContinuation = !hasScore && line.ucis.firstOrNull == move.uci;
              final lineLabel = hasScore ? '${i + 1}.' : '–';
              final scoreLabel = hasScore ? line.evaluation : (isPlayedContinuation ? 'Played' : 'Saved');
              return Material(
                color: selected ? palette.accent.withValues(alpha: .14)
                    : i.isEven ? palette.inset : palette.panel,
                child: InkWell(
                  key: ValueKey('saved-line-$i'),
                  onTap: () => _openVariation(line),
                  child: Semantics(
                    label: '${line.label}, evaluation ${line.evaluation}, ${line.sans.join(" ")}',
                    button: true, selected: selected,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 45),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(9, 6, 8, 6),
                        child: Row(children: [
                          SizedBox(width: 21, child: Text(lineLabel,
                            style: TextStyle(fontSize: 11, color: palette.muted, fontWeight: FontWeight.w700))),
                          Container(
                            width: 63,
                            padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 5),
                            decoration: BoxDecoration(color: palette.bg, borderRadius: BorderRadius.circular(6)),
                            child: Text(scoreLabel,
                              textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 12, color: i == 0 ? palette.accent : palette.text, fontWeight: FontWeight.w800))),
                          const SizedBox(width: 8),
                          Expanded(child: Text(line.sans.join(' '), maxLines: 2, overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: palette.text, fontWeight: FontWeight.w700))),
                          Icon(selected ? Icons.check_circle_outline : Icons.chevron_right,
                            size: 17, color: selected ? palette.accent : palette.muted),
                        ]),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }

  String get _initialFen => widget.match.initialFen ?? Chess.initial.fen;

  @override
  void initState() {
    super.initState();
    _reviewOwner = ref.read(appStateProvider.notifier).localOwnerKey;
    _playerSide = _resolvePlayerSide();
    _flipped = _playerSide == Side.black;
    // Paint board & move list immediately before depth-3 numbers arrive.
    _timeline = ChessGameController(initialFen: _initialFen, allowUndo: false, allowHints: false);
    for (final uci in widget.match.uciMoves) {
      if (!_timeline.playUci(uci)) break;
    }
    _openingPreview = GameReviewService.identifyOpening(widget.match.uciMoves);
    _progressTotal = _timeline.moves.length;
    if (_timeline.moves.isNotEmpty) {
      _cursor = _timeline.moves.length - 1;
    }

    if (widget.precomputedReport != null) {
      _report = widget.precomputedReport;
      _progressDone = _report!.moves.length;
      _progressTotal = _report!.moves.length;
      if (_report!.moves.isNotEmpty) _cursor = _report!.moves.length - 1;
    } else {
      unawaited(_loadCachedOrAnalyze());
    }
  }

  String? get _reviewCacheKey {
    final app = ref.read(appStateProvider);
    final id = ref.read(appStateProvider.notifier).apiClient.authenticatedUserId;
    if (!app.isGuest && id == null) return null;
    return 'game-review-v4:${id ?? 'guest'}:${widget.match.id}${_requestedFull ? ':full' : ''}';
  }

  Future<void> _loadCachedOrAnalyze() async {
    if (widget.reviewStreamFactory != null) {
      if (mounted) _startReviewStream();
      return;
    }
    _detachPreparedReview();
    if (_analysisBlocked) {
      if (mounted) setState(() => _error = 'Game analysis is unavailable while another game is active.');
      return;
    }
    if (!_requestedFull) {
      final notifier = ref.read(appStateProvider.notifier);
      final owner = notifier.localOwnerKey;
      final prepared = PreparedGameReview.acquire(
        match: widget.match, owner: owner, api: notifier.apiClient,
        database: ref.read(bootstrapProvider).database,
        ownerCurrent: () => notifier.localOwnerKey == owner,
      );
      _prepared = prepared;
      prepared.addListener(_onPreparedReview);
      _onPreparedReview();
      return;
    }
    final cacheKey = _reviewCacheKey;
    GameReviewReport? local;
    if (cacheKey != null && mounted) {
      try {
        final cached = await ref.read(bootstrapProvider).database.getJson(cacheKey);
        if (!mounted || cacheKey != _reviewCacheKey) return;
        if (cached != null && cached['initialFen'] == _initialFen) {
          local = _decodeCachedReview(cached);
          if (_requestedFull && local?.analysisSource.contains('deeper') != true) local = null;
        }
      } catch (_) { /* incompatible cache is never executed */ }
    }
    if (widget.match.mode.toLowerCase().contains('online') && !_analysisBlocked) {
      try {
        final api = ref.read(appStateProvider.notifier).apiClient;
        final token = await api.loadToken();
        final revision = api.authRevision;
        final base = api.baseUrl;
        bool current() => mounted && cacheKey == _reviewCacheKey && !_analysisBlocked &&
            api.isCurrentAuth(token, revision) && api.baseUrl == base;
        if (token != null && token.isNotEmpty && current()) {
          final response = await api.getJson('/matches/${widget.match.id}/review')
              .timeout(const Duration(seconds: 4));
          if (!current()) return;
          final entries = _requestedFull ? [response['full']] :
              [response['full'], response['preferred'], response['normal']];
          GameReviewReport? privateSaved;
          for (final entry in entries) {
            if (entry is! Map) continue;
            final report = _decodeCachedReview(entry);
            if (report == null) continue;
            if (entry['verificationStatus'] == 'verified' &&
                entry['executionEnv'] == 'server_stockfish_v1') {
              _completedFull = entry['analysisLevel'] == 'full';
              _completeReview(report);
              unawaited(_saveLocalReview(report, cacheKey));
              return;
            }
            privateSaved ??= report;
          }
          final shared = await requestSharedReview(api,widget.match.id,
            level: _requestedFull ? 'full' : 'normal', isCurrent: current,
            onProgress: (done,total) {
              if(current())setState((){_progressDone=done;_progressTotal=total;});
            });
          if (!current()) return;
          if (shared != null) {
            final report = _decodeCachedReview(shared);
            if (report != null) {
              _completedFull = shared['analysisLevel'] == 'full';
              _completeReview(report);
              unawaited(_saveLocalReview(report, cacheKey));
              return;
            }
          }
          local ??= privateSaved;
        }
      } catch (_) { /* use saved on-device analysis */ }
    }
    if (!mounted || cacheKey != _reviewCacheKey) return;
    if (local != null) {
      _completedFull = local.analysisSource.contains('deeper');
      _completeReview(local);
      return;
    }
    _startReviewStream();
  }

  void _detachPreparedReview() {
    final prepared = _prepared;
    _prepared = null;
    prepared?.removeListener(_onPreparedReview);
    prepared?.release();
  }

  void _onPreparedReview() {
    final prepared = _prepared;
    if (!mounted || prepared == null || _report != null) return;
    if (!prepared.current || prepared.failed) {
      setState(() => _error = 'Review could not finish. Try again.');
      return;
    }
    final report = prepared.report;
    if (report != null) {
      _completedFull = prepared.full;
      _completeReview(report);
      if (prepared.freshLocal) unawaited(_syncReviewToServer(report));
    } else {
      setState(() {
        _progressDone = prepared.done;
        _progressTotal = prepared.total;
      });
    }
  }

  void _completeReview(GameReviewReport report) {
    if (!mounted) return;
    final tp = findTurningPoint(
      report,
      playerSide: _playerSide,
      initialFullmoveNumber: _timeline.initialFullmoveNumber,
      startsBlack: _timeline.initialSideToMove == Side.black,
    );
    setState(() {
      _report = report;
      _turningPoint = tp;
      _progressDone = report.moves.length;
      _progressTotal = report.moves.length;
      if (_navigatedWhileLoading) {
        _cursor = _cursor.clamp(-1, report.moves.length - 1);
        _showSummary = false;
      } else {
        _cursor = report.moves.length - 1;
        _showSummary = true;
      }
      _navigatedWhileLoading = false;
      _variation = null;
      _variationPly = 0;
      _error = null;
    });
    unawaited(ReviewBookmarkStore.load(
      ownerKey: _reviewOwner,
      matchId: widget.match.id,
      report: report,
      initialFullmoveNumber: _timeline.initialFullmoveNumber,
      startsBlack: _timeline.initialSideToMove == Side.black,
    ).then((bm) {
      if (mounted && identical(_report, report) && bm != null) {
        setState(() => _resumeBookmark = bm);
      }
    }));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && identical(_report, report) &&
          _reviewOwner == ref.read(appStateProvider.notifier).localOwnerKey) {
        _recordOwnReviewStats(report);
      }
    });
  }

  Future<void> _saveLocalReview(GameReviewReport report, String? key) async {
    if (key == null || !mounted || key != _reviewCacheKey || widget.reviewStreamFactory != null ||
        report.analysisSource == GameReviewService.dartFallbackSource ||
        (_requestedFull && !_completedFull)) { return; }
    try {
      await ref.read(bootstrapProvider).database.putJson(key, {
        'initialFen': _initialFen, 'openingName': report.openingName,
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
      });
    } catch (_) {}
  }

  GameReviewReport? _decodeCachedReview(Map raw) => decodeStoredGameReview(raw,
    initialFen: _initialFen, game: _timeline,
    expectedPlyCount: widget.match.uciMoves.length, openingPreview: _openingPreview);

  void _startReviewStream() {
    if (_analysisBlocked) {
      setState(() => _error = 'Game analysis is unavailable while another game is active.');
      return;
    }
    unawaited(_reviewSub?.cancel() ?? Future<void>.value());
    final cacheKey = _reviewCacheKey;
    try {
      final stream = widget.reviewStreamFactory?.call(initialFen:_initialFen,uciMoves:widget.match.uciMoves,isActiveRankedGame:false) ??
        GameReviewService.analyzeGameStream(initialFen:_initialFen,uciMoves:widget.match.uciMoves,isActiveRankedGame:false,deeper:_requestedFull);
      _reviewSub = stream.listen(
        (evt) {
          if (!mounted) return;
          if (_report != null) return;
          if (widget.reviewStreamFactory == null && cacheKey != _reviewCacheKey) {
            setState(() => _error = 'Account changed. Reopen Game Review.');
            return;
          }
          if (evt.report != null) {
            _completedFull = _requestedFull && evt.report!.analysisSource.contains('deeper');
            _completeReview(evt.report!);
            unawaited(_saveLocalReview(evt.report!, cacheKey));
            unawaited(_syncReviewToServer(evt.report!));
          } else {
            setState(() {
              _progressDone = evt.done;
              _progressTotal = evt.total;
            });
          }
        },
        onDone: () {
          if (mounted && _report == null && _error == null) {
            setState(() => _error = 'Analysis ended without a complete report. Try again.');
          }
        },
        onError: (Object e) {
          if (!mounted) return;
          setState(() => _error = e.toString());
        },
      );
    } catch (e) {
      _error = e.toString();
    }
  }

  void _recordOwnReviewStats(GameReviewReport report) {
    final app = ref.read(appStateProvider);
    final names = {app.username.trim().toLowerCase(), app.displayName.trim().toLowerCase()}
        .where((name) => name.isNotEmpty).toSet();
    if (widget.match.mode.toLowerCase().contains('pass')) return;
    final isWhite = names.contains(widget.match.whiteName.trim().toLowerCase());
    final isBlack = names.contains(widget.match.blackName.trim().toLowerCase());
    if (isWhite == isBlack) return; // Never guess someone's side.
    final side = isWhite ? Side.white : Side.black;
    ref.read(appStateProvider.notifier).recordReviewStats(
      matchId: widget.match.id,
      brilliant: report.countFor(side, MoveQuality.brilliant),
      great: report.countFor(side, MoveQuality.great),
    );
  }

  /// Best-effort sync of completed on-device review into PostgreSQL shared cache.
  /// Strictly skipped for offline/local-only matches; never marks client data as verified.
  Future<void> _syncReviewToServer(GameReviewReport report) async {
    if (_reviewOwner != ref.read(appStateProvider.notifier).localOwnerKey || _analysisBlocked) return;
    final mode = widget.match.mode.toLowerCase();
    if (!mode.contains('online') || report.analysisSource == GameReviewService.dartFallbackSource) return;
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final revision = api.authRevision;
      final base = api.baseUrl;
      final token = await api.loadToken();
      bool current() => mounted && !_analysisBlocked && api.isCurrentAuth(token, revision) &&
          api.baseUrl == base && _reviewOwner == ref.read(appStateProvider.notifier).localOwnerKey;
      if (token == null || token.isEmpty || !current()) return;
      final existing = await api.getJson('/matches/${widget.match.id}/review');
      if (!current()) return;
      final jobs = existing['jobs'] as List<dynamic>? ?? const [];
      String? pgnHash;
      if (jobs.isNotEmpty && jobs.first is Map) {
        pgnHash = (jobs.first as Map)['pgnHash']?.toString();
      }
      if (pgnHash == null || pgnHash.length < 32) return;
      bool currentFormula(dynamic review) => review is Map &&
          review['accuracyFormulaVersion'] == GameReviewService.accuracyFormulaVersion;
      if (currentFormula(existing['full']) || (!_completedFull && currentFormula(existing['normal']))) return;

      final positions = report.moves.map((m) {
        final wdl = GameReviewService.computeWdlPercentages(m.evalAfterCp);
        return {
          'ply': m.ply,
          'moveNumber': _timeline.initialFullmoveNumber + ((m.ply - 1 + (_timeline.initialSideToMove == Side.black ? 1 : 0)) ~/ 2),
          'side': m.playedBy == Side.white ? 'w' : 'b',
          'playedUci': m.uci,
          'playedSan': m.san,
          if (m.bestAlternativeUci != null) 'bestUci': m.bestAlternativeUci,
          if (m.bestAlternativeSan != null) 'bestSan': m.bestAlternativeSan,
          'evalBeforeCp': m.evalBeforeCp.clamp(-30000, 30000),
          'evalAfterCp': m.evalAfterCp.clamp(-30000, 30000),
          'pvSan': m.principalVariationSan.take(12).toList(),
          'alternatives': ReviewVariation.alternativesPayload(m),
          'wdl': {'white': wdl.white, 'draw': wdl.draw, 'black': wdl.black},
          'classification': m.quality.name,
          if (m.actualDepth != null) 'depth': m.actualDepth,
          if (m.moveAccuracy != null) 'accuracy': m.moveAccuracy,
          if (m.accuracyInput != null) 'accuracyInput': m.accuracyInput!.toJson(),
          'isCritical': m.quality == MoveQuality.brilliant ||
              m.quality == MoveQuality.blunder ||
              m.quality == MoveQuality.missedOpportunity,
        };
      }).toList();

      final isStockfish = report.analysisSource.toLowerCase().contains('stockfish');
      final depths = report.moves.map((m) => m.actualDepth).whereType<int>().toList()..sort();
      if (!current()) return;
      await api.postJson('/matches/${widget.match.id}/review/submit', {
        'pgnHash': pgnHash,
        'analysisLevel': _completedFull ? 'full' : 'normal',
        'engineName': isStockfish ? 'Stockfish Light' : 'Hybrid Local Dart',
        'engineVersion': isStockfish ? 'multistockfish-light' : 'depth3-qsearch',
        'accuracyFormulaVersion': report.accuracyVersion,
        'classificationFormulaVersion': GameReviewService.classificationFormulaVersion,
        'wdlModelVersion': GameReviewService.wdlModelVersion,
        'executionEnv': 'android_on_device',
        if (depths.isNotEmpty) 'actualMinDepth': depths.first,
        if (depths.isNotEmpty) 'actualMaxDepth': depths.last,
        if (depths.isNotEmpty) 'actualAvgDepth': depths.reduce((a, b) => a + b) / depths.length,
        'whiteAccuracy': report.whiteAccuracy,
        'blackAccuracy': report.blackAccuracy,
        'openingName': report.openingName,
        'ecoCode': GameReviewService.identifyEcoCode(widget.match.uciMoves),
        'positions': positions,
      });
    } catch (_) {
      // Offline/unreachable cache sync must never disrupt reading the completed local review.
    }
  }

  @override
  void dispose() {
    _detachPreparedReview();
    _reviewSub?.cancel();
    _reviewScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    if (_reviewOwner != ref.read(appStateProvider.notifier).localOwnerKey) {
      return Scaffold(appBar: AppBar(title: const Text('Game Review')),
        body: const Center(child: Text('Account changed. Reopen Game Review.')));
    }
    final report = _report;
    final rawMoves = _timeline.moves;
    final analyzedMove = report != null && _cursor >= 0 && _cursor < report.moves.length
        ? report.moves[_cursor]
        : null;
    final rawMove = _cursor >= 0 && _cursor < rawMoves.length ? rawMoves[_cursor] : null;
    final variation = _variation;
    final inVariation = variation != null;
    final summaryBoard = _showSummary && !inVariation;
    final fen = inVariation ? variation.positions[_variationPly].fen
        : summaryBoard ? (rawMoves.isEmpty ? _initialFen : rawMoves.last.fenAfter)
        : analyzedMove?.fenAfter ?? rawMove?.fenAfter ?? _initialFen;
    final pos = Chess.fromSetup(Setup.parseFen(fen));
    // A terminal result is not a centipawn evaluation.
    final gameResult = _absoluteGameResult(widget.match);
    final finalMainPosition = !inVariation && (summaryBoard || _cursor == rawMoves.length - 1);
    final recordedRuleDraw = finalMainPosition && gameResult == '1/2-1/2' &&
        RegExp(r'repetition|fifty.?move|seventy.?five.?move', caseSensitive: false)
            .hasMatch(widget.match.terminationReason);
    final terminalResult = pos.isCheckmate
        ? (pos.turn == Side.white ? '0-1' : '1-0')
        : (pos.isStalemate || pos.isInsufficientMaterial || recordedRuleDraw)
            ? '1/2-1/2' : null;

    final bot = widget.match.botId != null ? boot.config.botById(widget.match.botId!) : null;
    final fallbackPlayerArmy = app.cosmetics.equippedPieceSetId;
    final whiteArmyId = widget.match.whiteArmyId ??
        (bot != null && widget.match.whiteName == bot.kingName ? bot.armyId : fallbackPlayerArmy);
    final blackArmyId = widget.match.blackArmyId ??
        (bot != null && widget.match.blackName == bot.kingName ? bot.armyId : fallbackPlayerArmy);

    final isPlayedBest = analyzedMove != null &&
        analyzedMove.bestAlternativeUci != null &&
        analyzedMove.bestAlternativeUci == analyzedMove.uci;

    // A best move belongs to fenBefore, not the already-played position.
    // Its independent variation is opened explicitly instead of drawing an
    // impossible arrow on the resulting game board.
    final arrows = <BoardArrow>[];

    final branchLast = inVariation && _variationPly > 0 ? NormalMove.fromUci(variation.ucis[_variationPly - 1]) : null;
    final lastFrom = inVariation ? branchLast?.from : analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).from
        : rawMove?.from;
    final lastTo = inVariation ? branchLast?.to : analyzedMove != null
        ? NormalMove.fromUci(analyzedMove.uci).to
        : rawMove?.to;

    final moveCount = report?.moves.length ?? rawMoves.length;
    final showProgress = report == null && _error == null;
    final isSummaryMode = _showSummary && !inVariation;
    final currentEvalCp = inVariation
        ? variation.evalWhiteCp
        : isSummaryMode
            ? report?.evalGraphCp.lastOrNull
            : analyzedMove?.evalAfterCp ?? report?.evalGraphCp.firstOrNull;
    String numberedMove(int index) {
      if (index < 0 || index >= rawMoves.length) return 'Starting position';
      final n = _timeline.initialFullmoveNumber + ((index + (_timeline.initialSideToMove == Side.black ? 1 : 0)) ~/ 2);
      return '$n${rawMoves[index].movedBy == Side.white ? "." : "..."} ${rawMoves[index].san}';
    }

    final palette = _ReviewPalette.of(context);
    Widget buildCoachCard({double? reservedHeight}) {
      final move = analyzedMove;
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 5, 10, 5),
        child: Container(
          height: reservedHeight == null ? null : reservedHeight - 10,
          decoration: BoxDecoration(
            color: palette.panel, borderRadius: BorderRadius.circular(12),
            border: Border.all(color: palette.border),
          ),
          child: SingleChildScrollView(
            key: ValueKey('coach-text-$_cursor-$inVariation'),
            primary: false,
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (_filterIndices.isNotEmpty)
                Row(children: [
                  Expanded(child: Text(
                    '${_filterSide == Side.white ? "White" : "Black"} ${_filterQuality!.displayLabel} · ${_filterIndices.indexOf(_cursor) + 1}/${_filterIndices.length}',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: palette.accent))),
                  InkWell(
                    borderRadius: BorderRadius.circular(6), onTap: () => _setMainCursor(_cursor),
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      child: Text('All moves', style: TextStyle(fontSize: 11, color: palette.accent, fontWeight: FontWeight.w700))),
                  ),
                ]),
              if (inVariation) ...[
                Text('Exploring ${variation.label} · ${terminalResult ?? variation.evaluation}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: palette.text, fontSize: 13)),
                const SizedBox(height: 4),
                Text(terminalResult != null ? 'Line ended · original game unchanged' : 'Saved line root evaluation · original game unchanged',
                  style: TextStyle(fontSize: 11, color: palette.muted)),
              ] else if (move != null) ...[
                Row(children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                    decoration: BoxDecoration(color: move.quality.badgeColor, borderRadius: BorderRadius.circular(6)),
                    child: Text('${move.quality.badgeSymbol} ${move.quality.displayLabel.toUpperCase()}',
                      maxLines: 1, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Color(0xFF0A1218))),
                  ),
                  const SizedBox(width: 7),
                  Expanded(child: Text(numberedMove(_cursor),
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: FontWeight.w800, color: palette.text, fontSize: 14))),
                  if (move.moveAccuracy != null)
                    Text('${move.moveAccuracy!.toStringAsFixed(1)}%',
                      style: TextStyle(color: palette.accent, fontWeight: FontWeight.w800, fontSize: 12)),
                ]),
                const SizedBox(height: 5),
                Text(move.explanation, style: TextStyle(fontSize: 12.5, height: 1.28, color: palette.text)),
                if (terminalResult == null && move.bestAlternativeSan != null && !isPlayedBest)
                  Padding(padding: const EdgeInsets.only(top: 3),
                    child: Text('Best  ${move.bestAlternativeSan}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: palette.accent))),
              ] else
                Text(rawMove == null ? 'Starting position' : numberedMove(_cursor),
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13, color: palette.muted)),
            ]),
          ),
        ),
      );
    }

    Widget buildBoardWidget() => ChessBoardWidget(
          board: pos.board,
          sideToMove: pos.turn,
          resolver: boot.resolver,
          whiteArmyId: whiteArmyId,
          blackArmyId: blackArmyId,
          boardTheme: boot.config.themeFor(app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast),
          interactive: false,
          flipped: _flipped,
          lastFrom: summaryBoard ? rawMoves.lastOrNull?.from : lastFrom,
          lastTo: summaryBoard ? rawMoves.lastOrNull?.to : lastTo,
          checkedKingSquare: pos.isCheck ? pos.board.kingOf(pos.turn) : null,
          showCoordinates: app.showCoordinates,
          externalCoordinates: true,
          showLegalHighlights: false,
          moveAnimationDuration: Duration(
            milliseconds: (240 / app.animationSpeed).round().clamp(90, 480),
          ),
          reducedMotion: app.reducedMotion,
          legalDestinationsFor: (_) => const {},
          isPromotionMove: (_, _) => false,
          arrows: isSummaryMode ? const [] : arrows,
          squareBadgeBuilder: (sq, sqSize) {
            if (isSummaryMode || inVariation || analyzedMove == null || sq != lastTo) return null;
            final badgeSize = (sqSize * 0.42).clamp(16.0, 22.0);
            return Container(
              width: badgeSize,
              height: badgeSize,
              decoration: BoxDecoration(
                color: analyzedMove.quality.badgeColor,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 1.4),
              ),
              child: Center(
                child: MoveQualityGlyph(
                  quality: analyzedMove.quality,
                  size: badgeSize * 0.58,
                  color: const Color(0xFF0A1218),
                ),
              ),
            );
          },
        );

    Widget buildEvalGraph() => Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 5),
      child: Container(
        decoration: BoxDecoration(color: palette.panel, borderRadius: BorderRadius.circular(10),
          border: Border.all(color: palette.border)),
        padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('EVALUATION TREND', style: TextStyle(color: palette.muted,
              letterSpacing: .7, fontSize: 9, fontWeight: FontWeight.w900))),
            Text('Tap graph to review', style: TextStyle(color: palette.muted, fontSize: 9)),
          ]),
          const SizedBox(height: 4),
          SizedBox(height: 28, child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LayoutBuilder(builder: (ctx, c) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) {
                final pts = report?.evalGraphWinPercent ?? const [];
                if (pts.length < 2 || moveCount <= 0) return;
                final ratio = (details.localPosition.dx / c.maxWidth).clamp(0.0, 1.0);
                _setMainCursor((ratio * moveCount).round() - 1);
              },
              child: CustomPaint(size: Size.infinite,
                painter: _EvalGraphPainter(report?.evalGraphWinPercent ?? const [])),
            )),
          )),
        ]),
      ),
    );

    Widget buildProgressOrError() => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (showProgress)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    child: Row(children: [
                      AnimatedSwitcher(
                        duration: app.reducedMotion ? Duration.zero : const Duration(milliseconds: 180),
                        child: Icon(Icons.insights_rounded,
                          key: ValueKey('review-work-${_progressTotal > 0 && _progressDone >= _progressTotal ? 3 : _progressDone % 3}'),
                          size: 24, color: palette.accent),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: Text('Reviewing moves…',
                        style: TextStyle(color: palette.text, fontWeight: FontWeight.w700))),

                    ]),
                  ),
                ),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                child: Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
                        ),
                        TextButton(
                          onPressed: () {
                            setState(() {
                              _error = null;
                              _progressDone = 0;
                            });
                            unawaited(_loadCachedOrAnalyze());
                          },
                          child: const Text('Retry'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );

    Widget buildAccuracyBoxes() {
      Widget playerCard(String name, Side side, double? accuracy) {
        final white = side == Side.white;
        final record = GameHistoryEntry(widget.match, metadata: widget.match.historyMetadata,
          playerSide: _playerSide);
        final avatar = record.avatarFor(side);
        final url = ref.read(appStateProvider.notifier).apiClient.participantAvatarUrl(
          userId: avatar.id, avatarUrl: avatar.url, avatarVersion: avatar.version,
          isAi: avatar.isAi, isCurrentPlayer: _playerSide == side,
        );
        return Expanded(child: Container(
          padding: const EdgeInsets.fromLTRB(11, 6, 11, 6),
          decoration: BoxDecoration(color: palette.panel,
            border: Border.all(color: palette.border), borderRadius: BorderRadius.circular(12)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              if (url != null)
                ClipOval(child: Image.network(url, width: 18, height: 18, fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const Icon(Icons.person, size: 18)))
              else Container(width: 12, height: 12,
                decoration: BoxDecoration(color: white ? const Color(0xFFF4F3E9) : const Color(0xFF111517),
                  borderRadius: BorderRadius.circular(3), border: Border.all(color: palette.muted))),
              const SizedBox(width: 6),
              Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontWeight: FontWeight.w700, color: palette.text, fontSize: 12))),
              Text(white ? 'WHITE' : 'BLACK', style: TextStyle(fontSize: 8, color: palette.muted, fontWeight: FontWeight.w800, letterSpacing: .5)),
            ]),
            const SizedBox(height: 5),
            Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: Text(report == null ? '—' : accuracy == null ? 'N/A' : '${accuracy.toStringAsFixed(1)}%',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 23, height: 1.04, fontWeight: FontWeight.w900, color: palette.accent))),
              Text(report == null ? 'PENDING' : report.analysisSource == GameReviewService.dartFallbackSource ? 'ESTIMATE' : 'ACCURACY', style: TextStyle(fontSize: 8, color: palette.muted, fontWeight: FontWeight.w700, letterSpacing: .3)),
            ]),
            if (report != null) Semantics(label: '${white ? "White" : "Black"} Accuracy: ${accuracy == null ? "N/A" : "${accuracy.toStringAsFixed(1)}%"}',
              container: true, child: const SizedBox.shrink()),
          ]),
        ));
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 5),
        child: Row(children: [
          playerCard(widget.match.whiteName, Side.white, report?.whiteAccuracy),
          const SizedBox(width: 7),
          playerCard(widget.match.blackName, Side.black, report?.blackAccuracy),
        ]),
      );
    }

    Widget buildTurningPointLink() {
      final tp = _turningPoint;
      if (report == null || tp == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 3),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => _setMainCursor(tp.index, openReview: true),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(children: [
              Icon(Icons.trending_down_rounded, size: 15, color: palette.accent),
              const SizedBox(width: 6),
              Expanded(child: Text(
                'Turning point · ${tp.moveLabel}',
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.accent, fontWeight: FontWeight.w800, fontSize: 12),
              )),
              Text(
                '−${tp.winLossPct} pp',
                style: TextStyle(color: palette.muted, fontSize: 11, fontWeight: FontWeight.w700),
              ),
            ]),
          ),
        ),
      );
    }

    Widget buildSummaryFooter() {
      final bm = report != null ? _resumeBookmark : null;
      return Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: palette.panel,
          border: Border(top: BorderSide(color: palette.border)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            Expanded(
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: palette.action,
                  foregroundColor: palette.onAction,
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: moveCount > 0
                    ? () => bm != null
                        ? _setMainCursor(bm.cursor, openReview: true, flipped: bm.flipped)
                        : _setMainCursor(_firstOwnMove, openReview: true)
                    : null,
                icon: const Icon(Icons.chevron_right, size: 20),
                label: Text(
                  bm != null ? 'Continue review · ${bm.moveLabel}' : 'Start Review',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15),
                ),
              ),
            ),
            if (bm != null) ...[
              const SizedBox(width: 6),
              TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _setMainCursor(_firstOwnMove, openReview: true, restart: true),
                child: const Text('Restart', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ],
          ]),
          if (report != null && !_completedFull && widget.reviewStreamFactory == null)
            TextButton(onPressed: _analysisBlocked ? null : () {
              setState(() {
                _requestedFull = true; _report = null; _progressDone = 0;
                _error = null; _showSummary = true; _turningPoint = null;
              });
              unawaited(_loadCachedOrAnalyze());
            }, child: const Text('Deeper review')),
        ]),
      );
    }

    Widget buildVariationCard() {
      final v = variation;
      if (v == null) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
        child: Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Exploring ${v.label} · ${v.evaluation}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: () => _setMainCursor(_cursor, keepFilter: true),
                      child: const Text('Return to game'),
                    ),
                  ],
                ),
                Text(_variationPly == 0 ? 'Root position' : v.sans.take(_variationPly).join(' ')),
                const Text(
                  'Original game is unchanged. Line evaluation refers to its root, not the current replay move.',
                  style: TextStyle(fontSize: 11, color: Colors.grey),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final filtered = _filterIndices.isNotEmpty;
    final filteredIndex = _filterIndices.indexOf(_cursor);
    final canGoNext = inVariation ? _variationPly < variation.ucis.length
        : filtered ? filteredIndex < _filterIndices.length - 1 : _cursor + 1 < moveCount;
    final canFinish = report != null && !inVariation && !canGoNext && moveCount > 0;
    final canGoPrev = inVariation ? _variationPly > 0
        : filtered ? filteredIndex > 0 : _cursor >= 0;
    void previousMain() => _setMainCursor(filtered ? _filterIndices[filteredIndex - 1] : _cursor - 1, keepFilter: filtered);
    void nextMain() => _setMainCursor(filtered ? _filterIndices[filteredIndex + 1] : _cursor + 1, keepFilter: filtered);

    Widget buildBottomNavBar() => Container(
          key: const ValueKey('review-sticky-nav'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: palette.panel,
            border: Border(top: BorderSide(color: palette.border)),
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(inVariation
                ? 'Line step $_variationPly / ${variation.ucis.length}'
                : '${numberedMove(_cursor)}  ·  Move ${(_cursor + 2) ~/ 2} of ${(moveCount + 1) ~/ 2}',
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            Row(children: [
              IconButton(
                tooltip: inVariation ? 'Line start' : 'Start',
                icon: const Icon(Icons.first_page),
                onPressed: inVariation ? () => setState(() => _variationPly = 0) : () => _setMainCursor(filtered ? _filterIndices.first : -1, keepFilter: filtered),
              ),
              IconButton(
                tooltip: inVariation ? 'Previous line move' : 'Back',
                icon: const Icon(Icons.chevron_left),
                onPressed: canGoPrev
                    ? (inVariation ? () => setState(() => _variationPly--) : previousMain)
                    : null,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Tooltip(
                  message: inVariation ? 'Next line move' : canFinish ? 'Finish Review' : 'Next',
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: palette.action,
                      foregroundColor: palette.onAction,
                      minimumSize: const Size(0, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: canFinish ? () => _showReviewSummary(clearBookmark: true) : canGoNext
                        ? (inVariation
                            ? () => setState(() => _variationPly++)
                            : nextMain)
                        : null,
                    icon: Icon(canFinish ? Icons.check : Icons.chevron_right, size: 18),
                    label: Text(
                      inVariation
                          ? 'Next ($_variationPly/${variation.ucis.length})'
                          : canFinish ? 'Finish Review' : 'Next',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: inVariation ? 'Line end' : 'End',
                icon: const Icon(Icons.last_page),
                onPressed: inVariation
                    ? () => setState(() => _variationPly = variation.ucis.length)
                    : (moveCount > 0 ? () => _setMainCursor(filtered ? _filterIndices.last : moveCount - 1, keepFilter: filtered) : null),
              ),
            ]),
          ]),
        );

    return Scaffold(
      backgroundColor: palette.bg,
      appBar: AppBar(
        backgroundColor: palette.panel,
        foregroundColor: palette.text,
        title: const FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('Game Review')),
        actions: [
          IconButton(
            tooltip: 'Flip board',
            icon: const Icon(Icons.swap_vert),
            onPressed: () {
              setState(() => _flipped = !_flipped);
              if (!_showSummary && !inVariation && _report != null && _cursor >= 0) {
                _persistBookmarkIfMainline(_cursor);
              }
            },
          ),
          if (!isSummaryMode)
            TextButton(
              onPressed: _showReviewSummary,
              child: Text('Summary', style: TextStyle(color: palette.accent, fontWeight: FontWeight.w700)),
            ),
          if (inVariation)
            IconButton(
              tooltip: 'Return to game',
              icon: const Icon(Icons.undo),
              onPressed: () => _setMainCursor(_cursor, keepFilter: true),
            ),
          PopupMenuButton<String>(
            tooltip: 'Review actions',
            onSelected: (choice) {
              final isPgn = choice == 'pgn';
              final pgn = isPgn ? GameHistoryEntry(widget.match, metadata: widget.match.historyMetadata,
                playerSide: _playerSide).exportPgn : null;
              if (isPgn && pgn == null) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Full PGN is unavailable for this record.')));
                return;
              }
              Clipboard.setData(ClipboardData(text: isPgn ? pgn! : fen));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text(isPgn ? 'PGN copied to clipboard' : 'FEN copied to clipboard')),
              );
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'pgn', child: Text('Copy PGN')),
              if (report != null) const PopupMenuItem(value: 'fen', child: Text('Copy FEN')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 820 && constraints.maxHeight >= 360;
            if (report != null && isWide) {
              // Laptop / tablet landscape: board + vertical eval bar beside Summary or Review panel.
              final boardSize = (constraints.maxHeight - 24).clamp(280.0, (constraints.maxWidth - 465).clamp(280.0, 620.0));
              return Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: SizedBox(
                          height: boardSize,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (currentEvalCp != null || terminalResult != null) ...[
                                _EvalBarVertical(evalCp: currentEvalCp, result: terminalResult, flipped: _flipped),
                                const SizedBox(width: 8),
                              ],
                              SizedBox(
                                width: boardSize,
                                height: boardSize,
                                child: buildBoardWidget(),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 400,
                    child: Container(
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        border: Border(left: BorderSide(color: Theme.of(context).dividerColor)),
                      ),
                      child: Column(
                        children: [
                          if (!isSummaryMode && !inVariation)
                            _PairedReviewStrip(
                              moves: rawMoves,
                              initialMoveNumber: _timeline.initialFullmoveNumber,
                              startsBlack: _timeline.initialSideToMove == Side.black,
                              activeIndex: _cursor,
                              analyzedMoves: report.moves,
                              onTapMove: _setMainCursor,
                            ),
                          Expanded(
                            child: ListView(
                              controller: _reviewScroll,
                              padding: const EdgeInsets.fromLTRB(2, 6, 2, 12),
                              children: isSummaryMode
                                  ? [
                                      if (gameResult != null || terminalResult != null)
                                        Center(child: Text('Result · ${terminalResult ?? gameResult}',
                                          style: const TextStyle(fontWeight: FontWeight.w800))),
                                      buildEvalGraph(),
                                      buildAccuracyBoxes(),
                                      buildTurningPointLink(),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                                        child: _QualitySummaryCard(report: report, onTapQuality: _openQuality),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
                                        child: Text(
                                          '${report.openingName} · ${(moveCount + 1) ~/ 2} moves\n${report.analysisSource == GameReviewService.dartFallbackSource ? 'Approximate local depth 3 (Stockfish unavailable)' : report.analysisSource} · ${report.accuracyVersion}',
                                          textAlign: TextAlign.center,
                                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                                        ),
                                      ),
                                    ]
                                  : [
                                      buildProgressOrError(),
                                      buildCoachCard(),
                                      if (inVariation) buildVariationCard(),
                                      buildEvalGraph(),
                                      if (terminalResult != null)
                                        Center(child: Text(pos.isCheckmate ? 'Checkmate · $terminalResult' : 'Game ended · $terminalResult')),
                                      if (analyzedMove != null && !inVariation && terminalResult == null)
                                        Padding(
                                          padding: const EdgeInsets.fromLTRB(10, 8, 10, 0),
                                          child: _savedLines(analyzedMove),
                                        ),
                                    ],
                            ),
                          ),
                          isSummaryMode ? buildSummaryFooter() : buildBottomNavBar(),
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            // Mobile portrait:
            // Summary mode ("Game Review Now On Mobile Apps"): Board -> Accuracy -> Classifications -> Eval graph -> Start Review
            // Review mode ("Game Review Now With New Features"): Move strip -> Coach bubble ABOVE board -> Eval bar -> Board -> Next bar
            if (isSummaryMode) {
              final previewSize = (constraints.maxWidth * .55).clamp(180.0, 245.0);
              return Column(
                children: [
                  Expanded(
                    child: ListView(
                      controller: _reviewScroll,
                      padding: const EdgeInsets.fromLTRB(0, 6, 0, 7),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                          child: Row(children: [
                            Icon(report == null ? Icons.insights_outlined : Icons.check_circle_outline,
                              size: 15, color: palette.accent),
                            const SizedBox(width: 5),
                            Text(report == null ? 'GAME SUMMARY' : 'REVIEW COMPLETE', style: TextStyle(color: palette.accent, fontSize: 10,
                              fontWeight: FontWeight.w900, letterSpacing: 1)),
                            const Spacer(),
                            Text('${(moveCount + 1) ~/ 2} moves', style: TextStyle(color: palette.muted, fontSize: 11)),
                          ]),
                        ),
                        buildAccuracyBoxes(),
                        buildTurningPointLink(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Container(
                            decoration: BoxDecoration(color: palette.inset, borderRadius: BorderRadius.circular(13),
                              border: Border.all(color: palette.border)),
                            padding: const EdgeInsets.fromLTRB(8, 7, 8, 5),
                            child: Column(children: [
                              Row(children: [
                                Text((terminalResult ?? gameResult) == null ? 'FINAL POSITION' : 'FINAL POSITION · ${terminalResult ?? gameResult}', style: TextStyle(color: palette.muted, fontSize: 9, fontWeight: FontWeight.w900, letterSpacing: .8)),
                                const SizedBox(width: 8),
                                Expanded(child: Text(report?.openingName ?? _openingPreview, textAlign: TextAlign.end, maxLines: 1,
                                  overflow: TextOverflow.ellipsis, style: TextStyle(color: palette.text, fontWeight: FontWeight.w700, fontSize: 11))),
                              ]),
                              const SizedBox(height: 5),
                              SizedBox(width: previewSize, height: previewSize, child: buildBoardWidget()),
                            ]),
                          ),
                        ),
                        if (report == null) buildProgressOrError() else ...[
                          buildEvalGraph(),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(10, 0, 10, 0),
                            child: _QualitySummaryCard(report: report, onTapQuality: _openQuality),
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 6, 14, 0),
                            child: Text('${report.analysisSource == GameReviewService.dartFallbackSource ? 'Approximate local depth 3 (Stockfish unavailable)' : report.analysisSource} · ${report.accuracyVersion}',
                              textAlign: TextAlign.center, style: TextStyle(fontSize: 9, color: palette.muted)),
                          ),
                        ],
                      ],
                    ),
                  ),
                  buildSummaryFooter(),
                ],
              );
            }

            final compact = constraints.maxHeight < 580;
            final textScale = MediaQuery.textScalerOf(context).scale(1);
            final coachHeight = (compact ? 86.0 : 96.0) + (textScale > 1 ? (textScale - 1) * 34 : 0);
            const stripHeight = 44.0;
            final evalHeight = 20.0 + (textScale > 1 ? (textScale - 1) * 8 : 0);
            final navBudget = 86.0 + (textScale > 1 ? (textScale - 1) * 18 : 0);
            final linesBudget = compact ? 52.0 : 92.0;
            final availableBoard = (constraints.maxHeight - coachHeight - stripHeight - evalHeight - navBudget - linesBudget).clamp(0.0, constraints.maxWidth - 16);
            return Column(
              children: [
                SizedBox(
                  height: stripHeight,
                  child: inVariation
                      ? Center(child: Text('Saved line · step $_variationPly/${variation.ucis.length}',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)))
                      : _PairedReviewStrip(
                          moves: rawMoves,
                          initialMoveNumber: _timeline.initialFullmoveNumber,
                          startsBlack: _timeline.initialSideToMove == Side.black,
                          activeIndex: _cursor,
                          analyzedMoves: report?.moves,
                          onTapMove: _setMainCursor,
                        ),
                ),
                // Explanation length must never change board location.
                SizedBox(height: coachHeight, child: buildCoachCard(reservedHeight: coachHeight)),
                SizedBox(height: evalHeight,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: currentEvalCp == null && terminalResult == null
                        ? const Center(child: Text('Evaluation unavailable', style: TextStyle(fontSize: 10)))
                        : _EvalBarHorizontal(evalCp: currentEvalCp, result: terminalResult),
                  ),
                ),
                Center(child: SizedBox(
                  key: const ValueKey('anchored-review-board'),
                  width: availableBoard, height: availableBoard,
                  child: buildBoardWidget(),
                )),
                Expanded(child: ListView(
                  key: ValueKey('saved-lines-$_cursor-$inVariation'),
                  padding: const EdgeInsets.fromLTRB(8, 5, 8, 4),
                  children: [
                    if (report == null) buildProgressOrError(),
                    if (terminalResult != null)
                      Center(child: Text(pos.isCheckmate ? 'Checkmate · $terminalResult' : 'Game ended · $terminalResult',
                        key: const ValueKey('review-terminal-result'), style: TextStyle(color: palette.text, fontWeight: FontWeight.w700)))
                    else if (analyzedMove != null) _savedLines(analyzedMove),
                  ],
                )),
                buildBottomNavBar(),
              ],
            );
          },
        ),
      ),
    );
  }
}

double _whiteEvalFraction(int? cp, String? result) => switch (result) {
  '1-0' => 1.0, '0-1' => 0.0, '1/2-1/2' => 0.5,
  _ => (0.5 + ((cp ?? 0).clamp(-1000, 1000) / 2000.0)).clamp(0.04, 0.96),
};

String _evalLabel(int? cp, String? result) {
  if (result != null) return result == '1/2-1/2' ? '½-½' : result;
  if (cp == null) return '–';
  if (cp >= 25000) return 'M+';
  if (cp <= -25000) return 'M−';
  return '${cp >= 0 ? '+' : ''}${(cp / 100.0).toStringAsFixed(1)}';
}

class _EvalBarVertical extends StatelessWidget {
  final int? evalCp;
  final String? result;
  final bool flipped;
  const _EvalBarVertical({required this.evalCp, this.result, required this.flipped});

  @override
  Widget build(BuildContext context) {
    final whitePct = _whiteEvalFraction(evalCp, result);
    return Semantics(
      label: 'White evaluation ${_evalLabel(evalCp, result)}',
      child: Column(children: [
        Text(_evalLabel(evalCp, result), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Expanded(child: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: Container(
            width: 24,
            color: const Color(0xFF34413F),
            child: FractionallySizedBox(
              key: const ValueKey('review-eval-white-fill'),
              alignment: flipped ? Alignment.topCenter : Alignment.bottomCenter,
              heightFactor: whitePct, widthFactor: 1,
              child: const ColoredBox(color: Color(0xFFEEF1E9)),
            ),
          ),
        )),
      ]),
    );
  }
}

class _EvalBarHorizontal extends StatelessWidget {
  final int? evalCp;
  final String? result;
  const _EvalBarHorizontal({required this.evalCp, this.result});

  @override
  Widget build(BuildContext context) {
    final whitePct = _whiteEvalFraction(evalCp, result);
    final label = _evalLabel(evalCp, result);
    final palette = _ReviewPalette.of(context);
    return Semantics(
      label: 'White evaluation $label',
      child: Row(children: [
        Expanded(child: ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: Container(height: 12, color: const Color(0xFF34413F),
            child: FractionallySizedBox(key: const ValueKey('review-eval-white-fill'),
              alignment: Alignment.centerLeft,
              widthFactor: whitePct, heightFactor: 1,
              child: const ColoredBox(color: Color(0xFFEEF1E9))),
          ),
        )),
        const SizedBox(width: 5),
        SizedBox(width: 48, child: Text(label, textAlign: TextAlign.end,
          maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: 10, height: 1, fontWeight: FontWeight.w900, color: palette.text))),
      ]),
    );
  }
}

class _QualitySummaryCard extends StatelessWidget {
  final GameReviewReport report;
  final void Function(Side side, MoveQuality quality) onTapQuality;
  const _QualitySummaryCard({required this.report, required this.onTapQuality});

  static const _tiers = [
    MoveQuality.brilliant,
    MoveQuality.great,
    MoveQuality.best,
    MoveQuality.excellent,
    MoveQuality.good,
    MoveQuality.book,
    MoveQuality.inaccuracy,
    MoveQuality.mistake,
    MoveQuality.blunder,
    MoveQuality.missedOpportunity,
    MoveQuality.forced,
    MoveQuality.checkmate,
  ];

  @override
  Widget build(BuildContext context) {
    final palette = _ReviewPalette.of(context);
    Widget countCell(Side side, MoveQuality quality) {
      final count = report.countFor(side, quality);
      return SizedBox(width: 80, height: 44,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('quality-${side.name}-${quality.name}'),
            onTap: count == 0 ? null : () => onTapQuality(side, quality),
            borderRadius: BorderRadius.circular(8),
            child: Semantics(label: '${side == Side.white ? "White" : "Black"} ${quality.displayLabel}: $count',
              button: count > 0,
              child: Center(child: Text('$count', style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w800,
                color: count == 0 ? palette.muted : palette.accent))),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(color: palette.panel, borderRadius: BorderRadius.circular(12),
        border: Border.all(color: palette.border)),
      padding: const EdgeInsets.fromLTRB(5, 7, 5, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(7, 0, 7, 7),
          child: Row(children: [
            Expanded(child: Text('Move Classifications', style: TextStyle(
              color: palette.text, fontWeight: FontWeight.w900, fontSize: 13))),
            Text('Tap a count', style: TextStyle(color: palette.muted, fontSize: 10)),
          ])),
        Row(children: [
          SizedBox(width: 80, child: Text('White', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: palette.muted, fontWeight: FontWeight.w900))),
          Expanded(child: Text('Classification', textAlign: TextAlign.center,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11, color: palette.muted, fontWeight: FontWeight.w900))),
          SizedBox(width: 80, child: Text('Black', textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, color: palette.muted, fontWeight: FontWeight.w900))),
        ]),
        for (final q in _tiers)
          Container(
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: palette.border.withValues(alpha: .65)))),
            child: Row(children: [
              countCell(Side.white, q),
              Expanded(child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(width: 20, height: 20, alignment: Alignment.center,
                  decoration: BoxDecoration(color: q.badgeColor, shape: BoxShape.circle),
                  child: MoveQualityGlyph(quality: q, size: 12.5, color: const Color(0xFF0A1218))),
                const SizedBox(width: 5),
                Flexible(child: Text(q.displayLabel, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: palette.text))),
              ])),
              countCell(Side.black, q),
            ]),
          ),
        Row(
          key: const ValueKey('review-quality-totals'),
          children: [
            SizedBox(width: 80, height: 44, child: Center(child: Text(
              '${report.moves.where((move) => move.playedBy == Side.white).length}',
              style: TextStyle(fontSize: 14, color: palette.text, fontWeight: FontWeight.w900)))),
            Expanded(child: Text('Total', textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: palette.text, fontWeight: FontWeight.w900))),
            SizedBox(width: 80, height: 44, child: Center(child: Text(
              '${report.moves.where((move) => move.playedBy == Side.black).length}',
              style: TextStyle(fontSize: 14, color: palette.text, fontWeight: FontWeight.w900)))),
          ],
        ),
      ]),
    );
  }
}

class _EvalGraphPainter extends CustomPainter {
  final List<double> winPercents;
  const _EvalGraphPainter(this.winPercents);

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()..color = Colors.grey.withValues(alpha: 0.4),
    );
    if (winPercents.length < 2) return;

    final fillWhite = Path()..moveTo(0, size.height);
    final linePath = Path();
    for (int i = 0; i < winPercents.length; i++) {
      final x = (i / (winPercents.length - 1)) * size.width;
      final pct = winPercents[i].clamp(0.0, 100.0) / 100.0;
      final y = size.height * (1.0 - pct);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillWhite.lineTo(x, y);
      } else {
        linePath.lineTo(x, y);
        fillWhite.lineTo(x, y);
      }
    }
    fillWhite.lineTo(size.width, size.height);
    fillWhite.close();
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF23272C));
    canvas.drawPath(fillWhite, Paint()..color = const Color(0xFFEEF1F5));
    canvas.drawLine(
      Offset(0, midY),
      Offset(size.width, midY),
      Paint()..color = Colors.grey.withValues(alpha: 0.55),
    );
    canvas.drawPath(
      linePath,
      Paint()
        ..color = const Color(0xFF5D9948)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _EvalGraphPainter oldDelegate) => oldDelegate.winPercents != winPercents;
}

/// Every row of chess notation is one numbered turn with White and Black half-moves.
/// Fixed pair widths make jumping to a move precise, including custom Black-to-move FENs.
class _PairedReviewStrip extends StatefulWidget {
  final List<MoveRecord> moves;
  final int initialMoveNumber;
  final bool startsBlack;
  final int activeIndex;
  final List<AnalyzedMove>? analyzedMoves;
  final ValueChanged<int> onTapMove;
  const _PairedReviewStrip({required this.moves, required this.initialMoveNumber,
    required this.startsBlack, required this.activeIndex, this.analyzedMoves, required this.onTapMove});
  @override
  State<_PairedReviewStrip> createState() => _PairedReviewStripState();
}

class _PairedReviewStripState extends State<_PairedReviewStrip> {
  static const double pairWidth = 154;
  final _controller = ScrollController();
  int get _offset => widget.startsBlack ? 1 : 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActive());
  }
  @override
  void didUpdateWidget(covariant _PairedReviewStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeIndex != widget.activeIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollActive());
    }
  }
  void _scrollActive() {
    if (!mounted || !_controller.hasClients) return;
    final pair = widget.activeIndex < 0 ? 0 : (widget.activeIndex + _offset) ~/ 2;
    final viewport = _controller.position.viewportDimension;
    final target = (pair * pairWidth - (viewport - pairWidth) / 2).clamp(0.0, _controller.position.maxScrollExtent);
    _controller.animateTo(target, duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
  }
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget cell(int index, String side) {
      if (index < 0 || index >= widget.moves.length) {
        return const Expanded(child: Center(child: Text('–')));
      }
      final active = index == widget.activeIndex;
      final quality = (widget.analyzedMoves != null && index < widget.analyzedMoves!.length)
          ? widget.analyzedMoves![index].quality : null;
      return Expanded(child: Material(
        color: active ? _ReviewPalette.of(context).accent.withValues(alpha: .20) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          key: ValueKey('review-ply-$index'),
          borderRadius: BorderRadius.circular(6),
          onTap: () => widget.onTapMove(index),
          child: Semantics(label: '$side ${widget.moves[index].san}', selected: active,
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 7),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Flexible(child: Text(widget.moves[index].san, maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: active ? _ReviewPalette.of(context).accent : colors.onSurface, fontWeight: active ? FontWeight.w800 : FontWeight.w500))),
                if (quality != null) ...[
                  const SizedBox(width: 2),
                  MoveQualityGlyph(quality: quality, color: quality.badgeColor, size: 10),
                ],
              ])),
          ),
        ),
      ));
    }
    final pairs = (widget.moves.length + _offset + 1) ~/ 2;
    return SizedBox(height: 44,
      child: ListView.builder(controller: _controller, scrollDirection: Axis.horizontal,
        itemExtent: pairWidth, itemCount: pairs,
        itemBuilder: (context, pair) {
          final whiteIndex = pair * 2 - _offset;
          return Container(padding: const EdgeInsets.symmetric(horizontal: 3),
            decoration: BoxDecoration(border: Border(right: BorderSide(color: colors.outlineVariant))),
            child: Row(children: [
              SizedBox(width: 26, child: Text('${widget.initialMoveNumber + pair}.',
                textAlign: TextAlign.center, style: TextStyle(color: colors.onSurfaceVariant, fontSize: 11))),
              cell(whiteIndex, 'White'), cell(whiteIndex + 1, 'Black'),
            ]),
          );
        }),
    );
  }
}
