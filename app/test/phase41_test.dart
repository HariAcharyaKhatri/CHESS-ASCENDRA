import 'dart:io' as io;
import 'package:chess_ascendra/core/config/app_config.dart';
import 'package:chess_ascendra/data/local/app_database.dart';
import 'package:chess_ascendra/data/network/api_client.dart';
import 'package:chess_ascendra/domain/analysis/game_review_service.dart';
import 'package:chess_ascendra/domain/analysis/review_insights.dart';
import 'package:chess_ascendra/domain/services/asset_resolver.dart';
import 'package:chess_ascendra/features/auth/skill_placement.dart';
import 'package:chess_ascendra/state/app_state.dart';
import 'package:dartchess/dartchess.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubPlacementApi extends AscendraApiClient {
  _StubPlacementApi() : super(baseUrl: 'https://example.invalid');
  @override
  Future<Map<String, dynamic>> getJson(String path, {Duration? timeout}) async => {
        'puzzles': [
          {'id': 1, 'fen': '6k1/5ppp/8/8/8/8/5PPP/R5K1 w - - 0 1'},
          {'id': 2, 'fen': 'r1bqkb1r/pppp1ppp/2n2n2/4p2Q/2B1P3/8/PPPP1PPP/RNB1K1NR w KQkq - 4 4'},
          {'id': 3, 'fen': '5k2/R7/5K2/8/8/8/8/8 w - - 0 1'},
        ],
      };
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('ReviewBookmarkStore scopes by owner, game, report compatibility, and exact move', () async {
    final move1 = AnalyzedMove(
      ply: 1,
      san: 'e4',
      uci: 'e2e4',
      fenBefore: 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1',
      fenAfter: 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1',
      playedBy: Side.white,
      evalAfterCp: 20,
      winPercentAfter: 52,
      cpLoss: 0,
      actualDepth: 12,
      quality: MoveQuality.best,
      explanation: '',
    );
    final move2 = AnalyzedMove(
      ply: 2,
      san: 'Nf6',
      uci: 'g8f6',
      fenBefore: move1.fenAfter,
      fenAfter: 'rnbqkb1r/pppppppp/5n2/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq - 1 2',
      playedBy: Side.black,
      evalAfterCp: 35,
      winPercentAfter: 54,
      cpLoss: 15,
      actualDepth: 12,
      quality: MoveQuality.good,
      explanation: '',
    );
    final report = GameReviewReport(
      openingName: 'Alekhine',
      evalGraphCp: const [20, 20, 35],
      evalGraphWinPercent: const [52, 52, 54],
      moves: [move1, move2],
      whiteAccuracy: 95,
      blackAccuracy: 90,
      accuracyVersion: 'v4',
    );
    await ReviewBookmarkStore.save(const ReviewBookmark(
      ownerKey: 'user:1',
      matchId: 'm1',
      cursor: 1,
      moveLabel: '1…Nf6',
      flipped: true,
      totalPlies: 2,
      accuracyVersion: 'v4',
      updatedAtMs: 1000,
    ));
    expect((await ReviewBookmarkStore.load(ownerKey: 'user:1', matchId: 'm1', report: report))?.moveLabel, '1…Nf6');
    expect(await ReviewBookmarkStore.load(ownerKey: 'user:2', matchId: 'm1', report: report), isNull);
    final incompat = GameReviewReport(
      openingName: 'Alekhine',
      evalGraphCp: const [20, 20, 35],
      evalGraphWinPercent: const [52, 52, 54],
      moves: [move1, move2],
      whiteAccuracy: 95,
      blackAccuracy: 90,
      accuracyVersion: 'v3',
    );
    expect(await ReviewBookmarkStore.load(ownerKey: 'user:1', matchId: 'm1', report: incompat), isNull);
  });

  test('findTurningPoint skips forced/book moves and returns largest >=10pp loss', () {
    final report = GameReviewReport(
      openingName: 'Test',
      evalGraphCp: const [0, 0, -250, -250],
      evalGraphWinPercent: const [50, 50, 25, 25],
      moves: const [
        AnalyzedMove(
          ply: 1,
          san: 'e4',
          uci: 'e2e4',
          fenBefore: '',
          fenAfter: '',
          playedBy: Side.white,
          evalAfterCp: 0,
          winPercentAfter: 50,
          cpLoss: 0,
          isBookMove: true,
          actualDepth: 12,
          quality: MoveQuality.book,
          explanation: '',
        ),
        AnalyzedMove(
          ply: 2,
          san: 'f6',
          uci: 'f7f6',
          fenBefore: '',
          fenAfter: '',
          playedBy: Side.black,
          evalAfterCp: -250,
          winPercentAfter: 25,
          cpLoss: 250,
          actualDepth: 12,
          quality: MoveQuality.blunder,
          bestAlternativeSan: 'e5',
          explanation: '',
          accuracyInput: ReviewAccuracyInput(
            best: (type: 'cp', value: 0),
            played: (type: 'cp', value: -250),
            depth: 12,
          ),
        ),
      ],
      whiteAccuracy: 95,
      blackAccuracy: 45,
    );
    expect(findTurningPoint(report, playerSide: Side.white), isNull);
    final tp = findTurningPoint(report, playerSide: Side.black);
    expect(tp, isNotNull);
    expect(tp!.moveLabel, '1…f6');
    expect(tp.bestAlternativeSan, 'e5');
    expect(tp.winLossPct, greaterThan(15));
  });

  testWidgets('SkillPlacement rejects illegal moves without using a puzzle attempt', (tester) async {
    final config = AppRegistryConfig.parseFromJsonStrings(
      registryJson: io.File('assets/config/bot_army_registry.v1.json').readAsStringSync(),
      economyJson: io.File('assets/config/reward_economy.v1.json').readAsStringSync(),
      gatesJson: io.File('assets/config/progression_gates.v1.json').readAsStringSync(),
      manifestJson: io.File('assets/manifests/armies_manifest.json').readAsStringSync(),
    );
    final boot = AppBootstrapData(
      config: config,
      resolver: PieceAssetResolver(availableAssets: const {}),
      database: LocalDriftDatabase(NativeDatabase.memory()),
      prefs: LocalPreferences(),
      darkMode: true,
      onboarded: true,
      autoRotate: true,
      soundEnabled: false,
      aiDepthCap: 2,
      backendUrl: 'https://example.invalid',
    );
    Map<String, dynamic>? latest;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          bootstrapProvider.overrideWithValue(boot),
          appStateProvider.overrideWith(() => _StubAppNotifier()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: 320,
                  child: StatefulBuilder(
                    builder: (context, setState) => SkillPlacement(
                      value: latest,
                      onChanged: (next) => setState(() => latest = next),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Advanced · 1600'));
    await tester.pumpAndSettle();

    // Illegal diagonal rook move: a1 -> e5 must NOT record an attempt.
    final a1 = find.bySemanticsLabel(RegExp(r'^a1 ♖'));
    await tester.ensureVisible(a1);
    await tester.tap(a1);
    await tester.pump();
    final e5 = find.bySemanticsLabel(RegExp(r'^e5 empty'));
    await tester.ensureVisible(e5);
    await tester.tap(e5);
    await tester.pump();
    expect(find.text('Illegal move — try again.'), findsOneWidget);
    expect(latest?['answers'], isNull);

    // Legal mate move: a1 -> a8 MUST record 'a1a8'.
    await tester.ensureVisible(a1);
    await tester.tap(a1);
    await tester.pump();
    final a8 = find.bySemanticsLabel(RegExp(r'^a8 empty'));
    await tester.ensureVisible(a8);
    await tester.tap(a8);
    await tester.pump();
    expect(latest?['answers'], ['a1a8']);
  });
}

class _StubAppNotifier extends AppStateNotifier {
  final _api = _StubPlacementApi();
  @override
  AscendraApiClient get apiClient => _api;
}
