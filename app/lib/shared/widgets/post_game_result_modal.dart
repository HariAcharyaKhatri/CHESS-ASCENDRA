import 'package:flutter/services.dart';
import 'package:dartchess/dartchess.dart' show Side;
import 'package:flutter/foundation.dart' as foundation;
import 'package:material_ui/material_ui.dart';

import 'country_flag_widget.dart';
import 'victory_review_preview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'square_avatar.dart';
import '../../domain/models/bot_model.dart';
import '../../domain/analysis/prepared_game_review.dart';
import '../../state/app_state.dart';

String formatTerminationReason(
  String rawReason, {
  required bool isDraw,
  required bool isWin,
  bool isAbort = false,
  bool neutral = false,
}) {
  final r = rawReason.toLowerCase();
  if (r == 'ai_engine_unavailable' || r == 'ai_engine_timeout') {
    return 'Game interrupted by server engine. No rating change.';
  }
  if (r == 'disconnect_abort') return 'Game aborted due to disconnection. No rating change.';
  if (r.contains('readiness') ||
      r == 'aborted_by_player' ||
      r == 'aborted_timeout' ||
      r == 'aborted_agreement') {
    return 'Game aborted before play began';
  }
  if (isAbort || r.contains('abort')) return 'Game aborted. No rating change.';
  if (isDraw &&
      (r.contains('timeout') || r.contains('time')) &&
      r.contains('insufficient')) {
    return 'Draw on time · insufficient mating material';
  }
  if (r.contains('checkmate') || r == 'mate') {
    return neutral
        ? 'Checkmate'
        : isWin
        ? 'You won by checkmate'
        : 'You lost by checkmate';
  }
  if (r.contains('disconnect')) {
    if (isDraw) return 'Draw by disconnection';
    return neutral
        ? 'Disconnection'
        : isWin
        ? 'Opponent disconnected'
        : 'Lost due to disconnection';
  }
  if (r.contains('timeout') || r.contains('time')) {
    return isDraw
        ? 'Draw on time'
        : neutral
        ? 'Time expired'
        : isWin
        ? 'You won on time'
        : 'You lost on time';
  }
  if (r.contains('resign')) {
    return neutral
        ? 'Resignation'
        : isWin
        ? 'Your opponent resigned'
        : 'You resigned';
  }
  if (r.contains('stalemate')) return 'Draw by stalemate';
  if (r.contains('repetition') ||
      r.contains('threefold') ||
      r.contains('fivefold')) {
    return 'Draw by repetition';
  }
  if (r.contains('insufficient')) return 'Draw by insufficient material';
  if (r.contains('50') || r.contains('75') || r.contains('fifty') || r.contains('seventy_five')) {
    return 'Draw by move rule';
  }
  if (isDraw || r.contains('agreement')) return 'Draw by agreement';
  return 'Game completed';
}

/// Structured data: unconfirmed ratings and rewards never render as an award.
class PostGameResultData {
  final String title, score, terminationReason, matchClassification;
  final String whiteName,
      blackName,
      whiteFlag,
      blackFlag,
      whiteCountryCode,
      blackCountryCode;
  final String? whiteAvatarUrl,
      blackAvatarUrl,
      whiteRatingText,
      blackRatingText;
  final Widget? whiteAvatar, blackAvatar, unlockArtwork, whiteRelicBadge, blackRelicBadge;
  final bool opponentIsAi,
      whiteIsAi,
      blackIsAi,
      isAbort,
      isCampaign,
      neutral,
      reducedMotion;
  final bool? isVictory, isDraw;
  final int? ratingBefore, ratingAfter, unlockedOpponentRating;
  final String? ratingCategory;
  final int xpAwarded, apAwarded;
  final String? rewardNote;
  final bool ratingPending;
  final bool settlementPending;
  final String? openingName,
      durationText,
      unlockedArmyName,
      unlockedOpponentName;
  final double? progression;
  final String? progressionLabel;
  final int totalMoves;
  final String pgn;

  const PostGameResultData({
    required this.title,
    required this.score,
    required this.terminationReason,
    required this.matchClassification,
    required this.whiteName,
    required this.blackName,
    this.whiteFlag = '🏳️',
    this.blackFlag = '🏳️',
    this.whiteCountryCode = 'UN',
    this.blackCountryCode = 'UN',
    this.whiteAvatarUrl,
    this.blackAvatarUrl,
    this.whiteAvatar,
    this.blackAvatar,
    this.whiteRelicBadge,
    this.blackRelicBadge,
    this.whiteRatingText,
    this.blackRatingText,
    this.opponentIsAi = false,
    this.whiteIsAi = false,
    this.blackIsAi = false,
    this.isVictory,
    this.isDraw,
    this.isAbort = false,
    this.neutral = false,
    this.isCampaign = false,
    this.reducedMotion = false,
    this.ratingBefore,
    this.ratingAfter,
    this.ratingCategory,
    this.ratingPending = false,
    this.settlementPending = false,
    this.xpAwarded = 0,
    this.apAwarded = 0,
    this.rewardNote,
    this.openingName,
    required this.totalMoves,
    this.durationText,
    required this.pgn,
    this.unlockedArmyName,
    this.unlockedOpponentName,
    this.unlockedOpponentRating,
    this.unlockArtwork,
    this.progression,
    this.progressionLabel,
  });
}

Future<void> showPostGameResultModal(
  BuildContext context, {
  required PostGameResultData data,
  foundation.ValueListenable<PostGameResultData?>? liveData,
  required VoidCallback onGameReview,
  VoidCallback? onRematch,
  String rematchLabel = 'Rematch',
  required VoidCallback onNewGame,
  required VoidCallback onReturnHome,
  VoidCallback? onViewOpponentProfile,
  bool opponentIsWhite = false,
  VoidCallback? onContinue,
  String continueLabel = 'Continue',
  bool skipAnimation = false,
  StoredMatchSummary? Function()? completedMatch,
  String? matchOwner,
  Side? playerSide,
  String newGameLabel = 'New Game',
  bool reviewAvailable = true,
}) {
  final reduce =
      skipAnimation ||
      data.reducedMotion ||
      MediaQuery.maybeOf(context)?.disableAnimations == true;
  return showDialog<void>(
    context: context,
    animationStyle: reduce ? AnimationStyle.noAnimation : const AnimationStyle(duration: Duration(milliseconds: 220), reverseDuration: Duration(milliseconds: 160)),
    barrierColor: Colors.black.withValues(alpha: 0.48),
    builder: (ctx) {
      Widget content(PostGameResultData data) {
      final s = Theme.of(ctx).colorScheme;
      final draw = data.isDraw ?? data.title.toLowerCase().contains('draw');
      final abort = data.isAbort || data.title.toLowerCase().contains('abort');
      final victory =
          !draw &&
          !abort &&
          (data.isVictory ?? data.title.toLowerCase().contains('vict'));
      final positive = victory || data.neutral;
      final accent = abort || draw
          ? s.onSurfaceVariant
          : positive
          ? (s.brightness == Brightness.dark
                ? const Color(0xFF62E5AD)
                : const Color(0xFF24704F))
          : (s.brightness == Brightness.dark
                ? const Color(0xFFE56873)
                : const Color(0xFFA12C39));
      final gold = s.brightness == Brightness.dark
          ? const Color(0xFFD9B76C)
          : const Color(0xFF806018);
      final hasUnlock =
          data.unlockedArmyName != null || data.unlockedOpponentName != null;
      final hasRating =
          !abort && !data.settlementPending && data.ratingBefore != null && data.ratingAfter != null;
      final score = abort
          ? '—'
          : data.score == '1/2-1/2'
          ? '½ – ½'
          : data.score.replaceAll('-', ' – ');
      void run(VoidCallback cb) {
        if (data.settlementPending) return;
        Navigator.pop(ctx);
        cb();
      }

      void openReview(StoredMatchSummary? summary) {
        if (summary != null && matchOwner != null) {
          final notifier = ProviderScope.containerOf(ctx, listen: false)
              .read(appStateProvider.notifier);
          if (notifier.localOwnerKey == matchOwner) {
            PreparedGameReview.reserveHandoff(
              match: summary, owner: matchOwner, api: notifier.apiClient);
          }
        }
        run(onGameReview);
      }

      void startGame(StoredMatchSummary? summary, VoidCallback action) {
        if (summary != null && matchOwner != null) {
          final notifier = ProviderScope.containerOf(ctx, listen: false)
              .read(appStateProvider.notifier);
          if (notifier.localOwnerKey == matchOwner) {
            PreparedGameReview.cancelForGameStart(
              match: summary, owner: matchOwner, api: notifier.apiClient);
          }
        }
        run(action);
      }

      void copyPgn() {
        Clipboard.setData(ClipboardData(text: data.pgn));
        ScaffoldMessenger.maybeOf(context)
            ?.showSnackBar(const SnackBar(content: Text('PGN copied')));
      }

      // The two real entry paths (live settlement and history result) use the
      // same compact mobile panel for wins, losses and draws.
      if (!data.isCampaign && matchOwner != null && MediaQuery.sizeOf(ctx).width <= 500) {
        final summary = data.settlementPending ? null : completedMatch?.call();
        final canReview = reviewAvailable && !data.settlementPending && !abort &&
            summary != null && summary.uciMoves.isNotEmpty;
        return Dialog(
          key: const ValueKey('match-result-fullscreen'),
          insetPadding: EdgeInsets.zero, backgroundColor: const Color(0xFF182521),
          shape: const RoundedRectangleBorder(), clipBehavior: Clip.antiAlias,
          child: SizedBox(width: MediaQuery.sizeOf(ctx).width, height: MediaQuery.sizeOf(ctx).height,
            child: _ReferenceMatchResult(
              data: data, playerSide: playerSide, winner: victory, draw: draw,
              abort: abort, reduce: reduce, owner: matchOwner,
              onClose: () => Navigator.pop(ctx),
              onShare: data.settlementPending || data.pgn.isEmpty ? null
                : () => shareCompletedGame(ctx, data.pgn, summary, matchOwner),
              onReview: canReview ? () => openReview(summary) : null,
              onRematch: onRematch == null || data.settlementPending || abort ? null : () => startGame(summary, onRematch),
              onNewGame: data.settlementPending ? null : () => startGame(summary, onNewGame),
              rematchLabel: rematchLabel, newGameLabel: newGameLabel,
              onOpponent: data.settlementPending || onViewOpponentProfile == null ? null
                : () => run(onViewOpponentProfile),
              preview: canReview ? VictoryReviewPreview(key: ValueKey('result-preview:${summary.id}'),
                match: summary, owner: matchOwner, reducedMotion: reduce, compact: true,
                playerSide: playerSide) : null,
            )),
        );
      }

      // Victory celebrates a completed game using live match data and dedicated
      // native vector emblem. Other outcomes retain their truthful neutral /
      // negative presentation instead of receiving a victory crown.
      if (victory) {
        final summary = data.settlementPending ? null : completedMatch?.call();
        final fullLayout = !data.isCampaign && MediaQuery.sizeOf(ctx).width <= 500;
        final body = _VictoryResultBody(
          data: data,
          reduce: reduce,
          fullLayout: fullLayout,
          score: score,
          onClose: () => Navigator.pop(ctx),
          onGameReview: () => openReview(fullLayout ? summary : null),
          onRematch: onRematch == null ? null : () => startGame(summary, onRematch),
          rematchLabel: rematchLabel,
          onNewGame: () => startGame(summary, onNewGame),
          onReturnHome: () => run(onReturnHome),
          onContinue: onContinue == null ? null : () => run(onContinue),
          continueLabel: continueLabel,
          opponentIsWhite: opponentIsWhite,
          onViewOpponentProfile: data.settlementPending || onViewOpponentProfile == null
              ? null : () => run(onViewOpponentProfile),
          onCopyPgn: copyPgn,
          reviewPreview: fullLayout && summary != null && summary.uciMoves.isNotEmpty && matchOwner != null
              ? VictoryReviewPreview(key: ValueKey('victory-preview:${summary.id}'),
                match: summary, owner: matchOwner, reducedMotion: reduce)
              : null,
          soundControl: fullLayout && matchOwner != null
              ? _VictorySoundToggle(owner: matchOwner) : null,
          onShare: !fullLayout || data.settlementPending || data.pgn.isEmpty || matchOwner == null
              ? null : () => shareCompletedGame(ctx, data.pgn, summary, matchOwner),
        );
        return Dialog(
          key: const ValueKey('victory-result-dialog'),
          insetPadding: fullLayout ? EdgeInsets.zero : const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
          backgroundColor: _victorySurface,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(fullLayout ? 0 : 22),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: fullLayout ? MediaQuery.sizeOf(ctx).width : 410,
              maxHeight: MediaQuery.sizeOf(ctx).height * (fullLayout ? 1 : .89),
            ),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: reduce ? 1 : 0, end: 1),
              duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: fullLayout
                  ? SizedBox(width: MediaQuery.sizeOf(ctx).width, height: MediaQuery.sizeOf(ctx).height, child: body)
                  : SingleChildScrollView(child: body),
              builder: (_, value, child) => Opacity(
                opacity: value, child: Transform.translate(
                  offset: Offset(0, (1 - value) * 10), child: child)),
            ),
          ),
        );
      }

      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close result',
            ),
          ),
          Center(
            child: SizedBox(
              width: 94,
              height: 74,
              child: CustomPaint(
                painter: _OutcomeArtwork(
                  accent: accent,
                  gold: gold,
                  victory: positive,
                  draw: draw,
                  abort: abort,
                ),
              ),
            ),
          ),
          Text(
            data.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 28,
              height: 1.15,
              fontWeight: FontWeight.w800,
              color: accent,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            data.terminationReason,
            textAlign: TextAlign.center,
            style: TextStyle(color: s.onSurfaceVariant, fontSize: 13),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _ResultPlayerCell(
                  name: data.whiteName,
                  onTap: opponentIsWhite && onViewOpponentProfile != null ? () => run(onViewOpponentProfile) : null,
                  countryCode: data.whiteCountryCode,
                  avatar: data.whiteAvatar,
                  relicBadge: data.whiteRelicBadge,
                  avatarUrl: data.whiteAvatarUrl,
                  ratingText: data.whiteRatingText,
                  isAi: data.whiteIsAi,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Text(
                  score,
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w900,
                    color: s.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Expanded(
                child: _ResultPlayerCell(
                  name: data.blackName,
                  onTap: !opponentIsWhite && onViewOpponentProfile != null ? () => run(onViewOpponentProfile) : null,
                  countryCode: data.blackCountryCode,
                  avatar: data.blackAvatar,
                  relicBadge: data.blackRelicBadge,
                  avatarUrl: data.blackAvatarUrl,
                  ratingText: data.blackRatingText,
                  isAi:
                      data.blackIsAi || (data.opponentIsAi && !data.whiteIsAi),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 9,
            runSpacing: 5,
            children: [
              Text(
                '${data.totalMoves} moves',
                style: TextStyle(color: s.onSurfaceVariant, fontSize: 11),
              ),
              Text(
                data.matchClassification,
                style: TextStyle(color: s.onSurfaceVariant, fontSize: 11),
              ),
              if (data.durationText != null)
                Text(
                  data.durationText!,
                  style: TextStyle(color: s.onSurfaceVariant, fontSize: 11),
                ),
              if (data.openingName != null && data.openingName!.isNotEmpty)
                Text(
                  data.openingName!,
                  style: TextStyle(color: s.onSurfaceVariant, fontSize: 11),
                ),
            ],
          ),
          if (data.settlementPending) ...[
            const Divider(height: 25),
            _PendingSettlement(data: data),
          ],
          if (!data.settlementPending && (hasRating ||
              data.ratingPending ||
              (!abort && (data.xpAwarded > 0 || data.apAwarded > 0)))) ...[
            const Divider(height: 25),
            if (hasRating)
              _RatingTransition(
                before: data.ratingBefore!,
                after: data.ratingAfter!,
                category: data.ratingCategory,
                reduce: reduce,
              )
            else if (data.ratingPending && !abort)
              Text(
                'Rating pending',
                textAlign: TextAlign.center,
                style: TextStyle(color: s.onSurfaceVariant),
              ),
            if (!abort && (data.xpAwarded > 0 || data.apAwarded > 0))
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 26,
                runSpacing: 10,
                children: [
                  if (data.xpAwarded > 0)
                    _RewardNumber(
                      label: 'XP',
                      value: data.xpAwarded,
                      color: accent,
                      reduce: reduce,
                    ),
                  if (data.apAwarded > 0)
                    _RewardNumber(
                      label: 'AP',
                      value: data.apAwarded,
                      color: gold,
                      reduce: reduce,
                    ),
                ],
              ),
          ],
          if (data.rewardNote != null) ...[
            const SizedBox(height: 8),
            Text(data.rewardNote!, textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: s.onSurfaceVariant)),
          ],
          if (!abort && (hasUnlock || data.progression != null)) ...[
            const Divider(height: 24),
            if (hasUnlock)
              Row(
                children: [
                  if (data.unlockArtwork != null) ...[
                    data.unlockArtwork!,
                    const SizedBox(width: 12),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'KINGDOM UNLOCKED',
                          style: TextStyle(
                            fontSize: 10,
                            letterSpacing: 1,
                            color: gold,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (data.unlockedArmyName != null)
                          Text(
                            data.unlockedArmyName!,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 16,
                            ),
                          ),
                        if (data.unlockedOpponentName != null)
                          Text(
                            'Next: ${data.unlockedOpponentName}',
                            style: TextStyle(color: s.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            if (data.progression != null) ...[
              const SizedBox(height: 10),
              Text(
                data.progressionLabel ?? 'Kingdom progress',
                style: TextStyle(color: s.onSurfaceVariant, fontSize: 11),
              ),
              const SizedBox(height: 6),
              TweenAnimationBuilder<double>(
                tween: Tween(
                  begin: reduce ? data.progression! : 0,
                  end: data.progression!,
                ),
                duration: reduce
                    ? Duration.zero
                    : const Duration(milliseconds: 450),
                builder: (_, v, _) => LinearProgressIndicator(
                  value: v.clamp(0.0, 1.0).toDouble(),
                  color: gold,
                ),
              ),
            ],
          ],
          if (!data.settlementPending) ...[
          const SizedBox(height: 20),
          FilledButton.icon(
            icon: Icon(
              data.isCampaign && onContinue != null
                  ? Icons.arrow_forward_rounded
                  : Icons.auto_graph_rounded,
            ),
            label: Text(
              data.isCampaign && onContinue != null
                  ? continueLabel
                  : abort
                  ? 'New Game'
                  : 'Game Review',
            ),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: () => run(
              data.isCampaign && onContinue != null
                  ? onContinue
                  : abort
                  ? onNewGame
                  : onGameReview,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            alignment: WrapAlignment.center,
            children: [
              if (data.isCampaign && !abort)
                OutlinedButton(
                  onPressed: () => run(onGameReview),
                  child: const Text('Game Review'),
                ),
              if (!abort && onRematch != null)
                OutlinedButton(
                  onPressed: () => run(onRematch),
                  child: Text(rematchLabel),
                ),
              if (!data.isCampaign && !abort)
                OutlinedButton(
                  onPressed: () => run(onNewGame),
                  child: const Text('New Game'),
                ),
              TextButton(
                onPressed: () => run(onReturnHome),
                child: const Text('Home'),
              ),
            ],
          ),
          if (!abort && data.pgn.isNotEmpty)
            Wrap(
              alignment: WrapAlignment.center,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 15),
                  label: const Text('Copy PGN'),
                  onPressed: copyPgn,
                ),

              ],
            ),
          ],
        ],
      );
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        backgroundColor: s.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 410,
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.86,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: reduce ? 1 : .94, end: 1),
              duration: reduce
                  ? Duration.zero
                  : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: body,
              builder: (_, value, child) =>
                  Transform.scale(scale: value, child: child),
            ),
          ),
        ),
      );
      }
      if (liveData == null) return content(data);
      return ValueListenableBuilder<PostGameResultData?>(
        valueListenable: liveData,
        builder: (_, value, _) => content(value ?? data),
      );
    },
  );
}

class _PendingSettlement extends StatelessWidget {
  final PostGameResultData data;
  final bool victoryStyle;
  const _PendingSettlement({required this.data, this.victoryStyle = false});
  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Column(
      children: [
        if (data.ratingBefore != null)
          Text('Current rating: ${data.ratingBefore}',
            style: TextStyle(fontWeight: FontWeight.w700, color: victoryStyle ? _victoryCream : null)),
        const SizedBox(height: 6),
        Text('Saving result… Rating and rewards will appear once confirmed.',
          style: TextStyle(color: victoryStyle ? _victoryMuted : null),
          textAlign: TextAlign.center),
      ],
    ),
  );
}

const _victorySurface = Color(0xFF0B2524);
const _victoryPanel = Color(0xFF143532);
const _victoryBorder = Color(0xFF31524C);
const _victoryCream = Color(0xFFFFF5E4);
const _victoryMuted = Color(0xFFB9CFCA);
const _victoryMint = Color(0xFF64F2B7);
const _victoryGold = Color(0xFFFFD581);

/// Compact native victory composition shared by every game mode and kingdom.
/// All scores, identities, rewards and unlocks come from the result data.
class _VictoryResultBody extends StatelessWidget {
  final PostGameResultData data;
  final bool reduce, fullLayout;
  final String score, rematchLabel, continueLabel;
  final VoidCallback onClose, onGameReview, onNewGame, onReturnHome, onCopyPgn;
  final VoidCallback? onContinue, onRematch, onViewOpponentProfile;
  final bool opponentIsWhite;
  final Widget? reviewPreview, soundControl;
  final VoidCallback? onShare;

  const _VictoryResultBody({
    required this.data,
    required this.reduce,
    this.fullLayout = false,
    required this.score,
    required this.onClose,
    required this.onGameReview,
    required this.onNewGame,
    required this.onReturnHome,
    required this.onCopyPgn,
    required this.rematchLabel,
    required this.continueLabel,
    this.onContinue,
    this.onRematch,
    this.onViewOpponentProfile,
    required this.opponentIsWhite,
    this.reviewPreview, this.soundControl, this.onShare,
  });

  @override
  Widget build(BuildContext context) {
    final campaignContinue = data.isCampaign && onContinue != null;
    final hasRating = !data.settlementPending && data.ratingBefore != null && data.ratingAfter != null;
    final hasRewards = !data.settlementPending && (data.xpAwarded > 0 || data.apAwarded > 0);
    final hasUnlock =
        data.unlockedArmyName != null || data.unlockedOpponentName != null;
    final whiteWon = data.score == '1-0';
    final blackWon = data.score == '0-1';
    final mainContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _VictoryHeader(
          title: data.title,
          reason: data.terminationReason,
          onClose: onClose,
          onShare: onShare,
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: _VictoryPlayer(
                      name: data.whiteName,
                      onTap: opponentIsWhite ? onViewOpponentProfile : null,
                      countryCode: data.whiteCountryCode,
                      avatar: data.whiteAvatar,
                  relicBadge: data.whiteRelicBadge,
                      avatarUrl: data.whiteAvatarUrl,
                      ratingText: data.whiteRatingText,
                      isAi: data.whiteIsAi,
                      won: whiteWon,
                      large: fullLayout,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 15, left: 2, right: 2),
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(
                          fontSize: 29,
                          height: 1.1,
                          fontWeight: FontWeight.w900,
                          color: _victoryCream,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        children: (whiteWon || blackWon)
                            ? [
                                TextSpan(
                                  text: whiteWon ? '1' : '0',
                                  style: TextStyle(
                                    color: whiteWon
                                        ? _victoryMint
                                        : _victoryCream,
                                  ),
                                ),
                                const TextSpan(text: ' – '),
                                TextSpan(
                                  text: blackWon ? '1' : '0',
                                  style: TextStyle(
                                    color: blackWon
                                        ? _victoryMint
                                        : _victoryCream,
                                  ),
                                ),
                              ]
                            : [TextSpan(text: score)],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                  Expanded(
                    child: _VictoryPlayer(
                      name: data.blackName,
                      onTap: !opponentIsWhite ? onViewOpponentProfile : null,
                      countryCode: data.blackCountryCode,
                      avatar: data.blackAvatar,
                  relicBadge: data.blackRelicBadge,
                      avatarUrl: data.blackAvatarUrl,
                      ratingText: data.blackRatingText,
                      isAi:
                          data.blackIsAi ||
                          (data.opponentIsAi && !data.whiteIsAi),
                      won: blackWon,
                      large: fullLayout,
                    ),
                  ),
                ],
              ),
              if (fullLayout) ...[
                const SizedBox(height: 18),
                Row(children: [
                  if (soundControl != null) ...[soundControl!, const SizedBox(width: 8)],
                  if (onRematch != null)
                    Expanded(child: OutlinedButton(
                      onPressed: data.settlementPending ? null : onRematch,
                      child: Text(rematchLabel),
                    )),
                  if (onRematch != null) const SizedBox(width: 8),
                  Expanded(child: OutlinedButton(
                    onPressed: data.settlementPending ? null : onNewGame,
                    child: const Text('New Game'),
                  )),
                ]),
              ],
              const SizedBox(height: 12),
              Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 7,
                runSpacing: 3,
                children: [
                  const Icon(
                    Icons.grid_view_rounded,
                    size: 13,
                    color: _victoryMuted,
                  ),
                  Text(
                    '${data.totalMoves} moves',
                    style: const TextStyle(
                      fontSize: 10.5,
                      height: 1.1,
                      color: _victoryMuted,
                    ),
                  ),
                  if (!data.isCampaign &&
                      data.matchClassification.isNotEmpty) ...[
                    const Text('·', style: TextStyle(color: _victoryMuted)),
                    Text(
                      data.matchClassification,
                      style: const TextStyle(
                        fontSize: 11,
                        color: _victoryMuted,
                      ),
                    ),
                  ],
                  if (data.openingName?.isNotEmpty == true) ...[
                    const Text('·', style: TextStyle(color: _victoryMuted)),
                    Text(
                      data.openingName!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: _victoryCream,
                      ),
                    ),
                  ],
                  if (data.durationText != null) ...[
                    const Text('·', style: TextStyle(color: _victoryMuted)),
                    Text(
                      data.durationText!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: _victoryMuted,
                      ),
                    ),
                  ],
                ],
              ),
              if (data.settlementPending) ...[
                const Divider(height: 20, color: _victoryBorder),
                _PendingSettlement(data: data, victoryStyle: true),
              ],
              if (!data.settlementPending && (hasRating || data.ratingPending)) ...[
                const Divider(height: 20, color: _victoryBorder),
                if (hasRating)
                  _RatingTransition(
                    before: data.ratingBefore!,
                    after: data.ratingAfter!,
                    category: data.ratingCategory,
                    reduce: reduce,
                    victoryStyle: true,
                  )
                else
                  const Text(
                    'Rating pending',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: _victoryMuted),
                  ),
              ],
              if (hasRewards) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    if (data.xpAwarded > 0)
                      Expanded(
                        child: _VictoryReward(
                          label: 'XP',
                          value: data.xpAwarded,
                          color: _victoryMint,
                          reduce: reduce,
                        ),
                      ),
                    if (data.xpAwarded > 0 && data.apAwarded > 0)
                      const SizedBox(width: 8),
                    if (data.apAwarded > 0)
                      Expanded(
                        child: _VictoryReward(
                          label: 'AP',
                          value: data.apAwarded,
                          color: _victoryGold,
                          reduce: reduce,
                        ),
                      ),
                  ],
                ),
              ],
              if (data.rewardNote != null) ...[
                const SizedBox(height: 8),
                Text(data.rewardNote!, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, color: _victoryMuted)),
              ],
              if (hasUnlock) ...[
                const SizedBox(height: 10),
                _KingdomUnlockBanner(data: data),
              ] else if (data.progression != null) ...[
                const SizedBox(height: 12),
                Text(
                  data.progressionLabel ?? 'Kingdom progress',
                  style: const TextStyle(color: _victoryMuted, fontSize: 11),
                ),
                const SizedBox(height: 5),
                TweenAnimationBuilder<double>(
                  tween: Tween(
                    begin: reduce ? data.progression! : 0,
                    end: data.progression!,
                  ),
                  duration: reduce
                      ? Duration.zero
                      : const Duration(milliseconds: 450),
                  builder: (_, value, _) => LinearProgressIndicator(
                    value: value.clamp(0.0, 1.0).toDouble(),
                    color: _victoryGold,
                    backgroundColor: const Color(0xFF234D47),
                  ),
                ),
              ],
              if (!fullLayout) ...[
              if (!data.settlementPending) ...[
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: const [
                    BoxShadow(color: Color(0xFF087652), offset: Offset(0, 4)),
                  ],
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    backgroundColor: _victoryMint,
                    foregroundColor: const Color(0xFF04251B),
                    minimumSize: const Size.fromHeight(46),
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 12,
                    ),
                  ),
                  onPressed: campaignContinue ? onContinue : onGameReview,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          campaignContinue ? continueLabel : 'Game Review',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(campaignContinue ? Icons.arrow_forward_rounded : Icons.star_rounded, size: 23),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (campaignContinue)
                    Expanded(
                      child: _VictoryAction(
                        icon: Icons.bar_chart_rounded,
                        label: 'Game Review',
                        onPressed: onGameReview,
                      ),
                    ),
                  if (onRematch != null)
                    Expanded(
                      child: _VictoryAction(
                        icon: Icons.autorenew_rounded,
                        label: rematchLabel,
                        onPressed: onRematch!,
                      ),
                    ),
                  if (!campaignContinue)
                    Expanded(
                      child: _VictoryAction(
                        icon: Icons.add_circle_outline_rounded,
                        label: 'New Game',
                        onPressed: onNewGame,
                      ),
                    ),
                  Expanded(
                    child: _VictoryAction(
                      icon: Icons.home_outlined,
                      label: 'Home',
                      onPressed: onReturnHome,
                    ),
                  ),
                  if (data.pgn.isNotEmpty)
                    Expanded(
                      child: _VictoryAction(
                        icon: Icons.copy_rounded,
                        label: 'Copy PGN',
                        onPressed: onCopyPgn,
                      ),
                    ),
                ],
              ),
              ],
              ],
              if (reviewPreview != null) ...[
                const SizedBox(height: 14),
                reviewPreview!,
              ],
            ],
          ),
        ),
      ],
    );
    if (!fullLayout) return mainContent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: SingleChildScrollView(child: mainContent)),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              key: const ValueKey('victory-review-slot'),
              width: double.infinity,
              height: 34 + MediaQuery.textScalerOf(context).scale(18),
              child: data.settlementPending
              ? Container(
                height: 46, width: double.infinity, alignment: Alignment.center,
                decoration: BoxDecoration(color: _victoryPanel, borderRadius: BorderRadius.circular(15)),
                child: const Text('Preparing result…', style: TextStyle(color: _victoryMuted)),
              )
              : DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: const [
                    BoxShadow(color: Color(0xFF087652), offset: Offset(0, 4)),
                  ],
                ),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(15),
                    ),
                    backgroundColor: _victoryMint,
                    foregroundColor: const Color(0xFF04251B),
                    minimumSize: const Size.fromHeight(46),
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 12,
                    ),
                  ),
                  onPressed: campaignContinue ? onContinue : onGameReview,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          campaignContinue ? continueLabel : 'Game Review',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Icon(campaignContinue ? Icons.arrow_forward_rounded : Icons.star_rounded, size: 23),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            // Same footer geometry before and after settlement. No invented
            // rewards, and unfinished PGN/review can't be opened.
            Row(children: [
              Expanded(child: TextButton.icon(
                onPressed: data.settlementPending ? null : onReturnHome,
                icon: const Icon(Icons.home_outlined, size: 18),
                label: const Text('Home'),
              )),
              if (soundControl == null) Expanded(child: TextButton.icon(
                onPressed: data.settlementPending || data.pgn.isEmpty ? null : onCopyPgn,
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy PGN'),
              )),
            ]),
          ]),
        ),
      ],
    );

  }
}

/// Reference-style composition with original Ascendra colors/assets. The main
/// result and real rating/rewards render first; the review slots resolve later.
class _ReferenceMatchResult extends ConsumerWidget {
  final PostGameResultData data;
  final Side? playerSide;
  final bool winner, draw, abort, reduce;
  final String owner, rematchLabel, newGameLabel;
  final VoidCallback onClose;
  final VoidCallback? onShare, onReview, onRematch, onNewGame, onOpponent;
  final Widget? preview;
  const _ReferenceMatchResult({required this.data, required this.playerSide,
    required this.winner, required this.draw, required this.abort, required this.reduce,
    required this.owner, required this.onClose, required this.rematchLabel,
    required this.newGameLabel, this.onShare, this.onReview, this.onRematch,
    this.onNewGame, this.onOpponent, this.preview});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final theme = ref.watch(bootstrapProvider).config.themeFor(
      app.cosmetics.equippedBoardThemeId, highContrast: app.highContrast);
    final sameOwner = ref.read(appStateProvider.notifier).localOwnerKey == owner;
    if (!sameOwner) {
      return Center(child: TextButton(onPressed: onClose,
        child: const Text('Account changed · Close result')));
    }
    const bg = Color(0xFF182521);
    final title = abort ? 'Game aborted' : draw ? 'Draw' : data.neutral ? 'Game completed' :
        winner ? 'You Won!' : 'You Lost';
    final accent = winner ? _victoryMint : draw || data.neutral || abort ? _victoryCream : const Color(0xFFE56873);
    final ownWhite = playerSide != Side.black;
    Widget player(bool white) => _VictoryPlayer(
      name: white ? data.whiteName : data.blackName,
      onTap: (white != ownWhite) ? onOpponent : null,
      countryCode: white ? data.whiteCountryCode : data.blackCountryCode,
      avatar: white ? data.whiteAvatar : data.blackAvatar,
      avatarUrl: white ? data.whiteAvatarUrl : data.blackAvatarUrl,
      relicBadge: white ? data.whiteRelicBadge : data.blackRelicBadge,
      ratingText: white ? data.whiteRatingText : data.blackRatingText,
      isAi: white ? data.whiteIsAi : data.blackIsAi,
      won: white ? data.score == '1-0' : data.score == '0-1', large: true, square: true,
    );
    final before = data.ratingBefore;
    final after = data.ratingAfter;
    final delta = before != null && after != null ? after - before : null;
    final rating = after ?? before;
    Widget ratingBlock() => Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.bolt_rounded, size: 32, color: _victoryGold),
      if (rating != null)
        TweenAnimationBuilder<double>(tween: Tween(begin: reduce ? rating.toDouble() : (before ?? rating).toDouble(),
          end: rating.toDouble()), duration: reduce ? Duration.zero : const Duration(milliseconds: 650),
          curve: Curves.easeOutCubic, builder: (_, value, _) => FittedBox(fit: BoxFit.scaleDown,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${value.round()}', style: const TextStyle(color: _victoryCream, fontSize: 30, fontWeight: FontWeight.w900,
                fontFeatures: [FontFeature.tabularFigures()])),
              if (delta != null && delta != 0) Padding(padding: const EdgeInsets.only(left: 5),
                child: Text(delta > 0 ? '+$delta' : '−${delta.abs()}', style: TextStyle(
                  color: delta > 0 ? _victoryMint : const Color(0xFFE56873), fontWeight: FontWeight.w800))),
            ])))
      else const Text('—', style: TextStyle(color: _victoryMuted, fontSize: 28)),
      Text(data.settlementPending ? 'Rating · saving' : rating == null ? 'Rating unavailable' : 'Rating',
        textAlign: TextAlign.center, style: const TextStyle(color: _victoryMuted, fontWeight: FontWeight.w600)),
    ]);
    Widget awardsBlock() => Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.workspace_premium_outlined, size: 32, color: _victoryGold),
      if (data.settlementPending)
        const Text('—', style: TextStyle(color: _victoryMuted, fontSize: 28))
      else if (data.xpAwarded > 0 || data.apAwarded > 0) ...[
        if (data.xpAwarded > 0) _RewardNumber(label: 'XP', value: data.xpAwarded, color: _victoryMint, reduce: reduce, fontSize: 24),
        if (data.apAwarded > 0) _RewardNumber(label: 'AP', value: data.apAwarded, color: _victoryGold, reduce: reduce, fontSize: 20),
      ] else const Text('—', style: TextStyle(color: _victoryMuted, fontSize: 28)),
      Text(data.settlementPending ? 'Rewards · saving' : data.xpAwarded > 0 || data.apAwarded > 0 ? 'Rewards' : 'No rewards',
        textAlign: TextAlign.center, style: const TextStyle(color: _victoryMuted, fontWeight: FontWeight.w600)),
    ]);
    return ColoredBox(color: bg, child: Stack(children: [
      Positioned(top: 0, left: 0, right: 0, height: 270,
        child: CustomPaint(painter: _ResultBoardBackdrop(theme.lightSquare, theme.darkSquare, bg))),
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          IconButton(tooltip: 'Share game', onPressed: onShare, icon: const Icon(Icons.share_outlined, color: _victoryCream)),
          _VictorySoundToggle(owner: owner),
          const Spacer(),
          IconButton(tooltip: 'Close result', onPressed: onClose, icon: const Icon(Icons.close_rounded, color: _victoryCream)),
        ]),
        Expanded(child: LayoutBuilder(builder: (context, bounds) => SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ConstrainedBox(constraints: BoxConstraints(minHeight: bounds.maxHeight),
            child: Column(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            Column(mainAxisSize: MainAxisSize.min, children: [
            Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 34,
              height: 1.08, fontWeight: FontWeight.w900, color: accent)),
            const SizedBox(height: 5),
            Text(data.terminationReason, textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: _victoryCream)),
            const SizedBox(height: 16),
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: player(ownWhite)),
              const Padding(padding: EdgeInsets.only(top: 26), child: Text('VS', style: TextStyle(
                color: _victoryCream, fontSize: 24, fontWeight: FontWeight.w900))),
              Expanded(child: player(!ownWhite)),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: onRematch,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), backgroundColor: const Color(0xFF2B3B35)),
                child: Text(rematchLabel, textAlign: TextAlign.center))),
              const SizedBox(width: 8),
              Expanded(child: OutlinedButton(onPressed: onNewGame,
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48), backgroundColor: const Color(0xFF2B3B35)),
                child: Text(newGameLabel, textAlign: TextAlign.center))),
            ]),
            ]),
            Padding(padding: const EdgeInsets.symmetric(vertical: 10), child: Column(
              mainAxisSize: MainAxisSize.min, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(child: ratingBlock()), Expanded(child: awardsBlock()),
            ]),
            if (data.rewardNote != null) Padding(padding: const EdgeInsets.only(top: 7),
              child: Text(data.rewardNote!, textAlign: TextAlign.center, style: const TextStyle(color: _victoryMuted, fontSize: 11))),
            ])),
            if (preview != null) preview! else
              Padding(padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(data.settlementPending ? 'Saving result…' : 'Game review unavailable',
                  style: const TextStyle(color: _victoryMuted), textAlign: TextAlign.center)),
            ])),
          ))),
        Padding(padding: const EdgeInsets.fromLTRB(14, 4, 14, 10), child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(key: const ValueKey('result-pinned-review'), width: double.infinity,
            child: FilledButton.icon(onPressed: onReview,
              style: FilledButton.styleFrom(backgroundColor: _victoryMint, foregroundColor: const Color(0xFF04251B),
                minimumSize: const Size(0, 54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              icon: const Icon(Icons.star_rounded), label: Text(data.settlementPending ? 'Preparing result…' : 'Game Review',
                style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)))),
        ])),
      ]),
      if (winner && !reduce) Positioned.fill(child: IgnorePointer(child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0.0, end: 1.0), duration: const Duration(milliseconds: 1100),
        builder: (_, t, _) => CustomPaint(painter: _ResultConfetti(t)),
      ))),
    ]));
  }
}

class _ResultBoardBackdrop extends CustomPainter {
  final Color light, dark, bg;
  const _ResultBoardBackdrop(this.light, this.dark, this.bg);
  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / 5;
    final paint = Paint();
    for (var y = 0; y * cell < size.height; y++) {
      for (var x = 0; x < 5; x++) {
        paint.color = ((x+y).isEven ? light : dark).withValues(alpha: .42);
        canvas.drawRect(Rect.fromLTWH(x*cell, y*cell, cell, cell), paint);
      }
    }
    final rect = Offset.zero & size;
    paint.shader = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter,
      colors: [bg.withValues(alpha: .30), bg.withValues(alpha: .78), bg]).createShader(rect);
    canvas.drawRect(rect, paint);
  }
  @override
  bool shouldRepaint(covariant _ResultBoardBackdrop oldDelegate) => oldDelegate.light != light || oldDelegate.dark != dark || oldDelegate.bg != bg;
}

class _ResultConfetti extends CustomPainter {
  final double t;
  const _ResultConfetti(this.t);
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint();
    for (var i = 0; i < 26; i++) {
      final x = size.width * ((i*47%101)/101);
      final y = (i*29%160) + t*155;
      paint.color = (i.isEven ? _victoryGold : _victoryMint).withValues(alpha: (1-t)*.8);
      canvas.drawCircle(Offset(x,y), 2.0 + i%3, paint);
    }
  }
  @override
  bool shouldRepaint(covariant _ResultConfetti oldDelegate) => oldDelegate.t != t;
}

class _VictorySoundToggle extends ConsumerWidget {
  final String owner;
  const _VictorySoundToggle({required this.owner});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final audio = ref.watch(appStateProvider.select((app) => app.audioSettings));
    final notifier = ref.read(appStateProvider.notifier);
    return IconButton.outlined(
      tooltip: audio.gameplaySoundsEnabled ? 'Mute game sound' : 'Enable game sound',
      icon: Icon(audio.gameplaySoundsEnabled ? Icons.volume_up_outlined : Icons.volume_off_outlined),
      onPressed: notifier.localOwnerKey != owner ? null : () {
        final latest = ref.read(appStateProvider).audioSettings;
        if (notifier.localOwnerKey == owner) {
          notifier.updateAudioSettings(latest.copyWith(gameplaySoundsEnabled: !latest.gameplaySoundsEnabled));
        }
      },
    );
  }
}

Future<void> shareCompletedGame(BuildContext context, String pgn,
    StoredMatchSummary? match, String owner) async {
  final container = ProviderScope.containerOf(context, listen: false);
  if (container.read(appStateProvider.notifier).localOwnerKey != owner) return;
  // The existing review route enforces sign-in and the server's match privacy.
  // Offline games have no server URL, so their portable PGN is the share target.
  final link = match != null && match.isVerifiedServer &&
      match.mode.toLowerCase().contains('online')
      ? 'https://hariacharyakhatri.github.io/CHESS-ASCENDRA/#/review?matchId=${Uri.encodeQueryComponent(match.id)}'
      : null;
  final selection = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
    title: const Text('Share game'),
    children: [
      if (link != null) SimpleDialogOption(
        onPressed: () => Navigator.pop(ctx, link),
        child: const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.link),
          title: Text('Share game link'), subtitle: Text('Sign-in and game privacy apply'))),
      SimpleDialogOption(onPressed: () => Navigator.pop(ctx, pgn),
        child: const ListTile(contentPadding: EdgeInsets.zero, leading: Icon(Icons.description_outlined),
          title: Text('Share PGN'), subtitle: Text('Portable chess game notation'))),
    ],
  ));
  if (selection == null || !context.mounted ||
      container.read(appStateProvider.notifier).localOwnerKey != owner) {
    return;
  }
  try {
    await const MethodChannel('com.haryx.chessascendra/media').invokeMethod<void>(
      'shareGame', {'pgn': selection});
  } catch (_) {
    if (!context.mounted || container.read(appStateProvider.notifier).localOwnerKey != owner) return;
    await Clipboard.setData(ClipboardData(text: selection));
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Copied to clipboard')));
    }
  }
}

class _VictoryHeader extends StatelessWidget {
  final String title, reason;
  final VoidCallback onClose;
  final VoidCallback? onShare;
  const _VictoryHeader({
    required this.title,
    required this.reason,
    required this.onClose,
    this.onShare,
  });

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      SizedBox(
        width: double.infinity,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(34, 15, 34, 5),
          child: Column(
            children: [
              const SizedBox(
                key: ValueKey('victory-emblem'),
                width: 76,
                height: 48,
                child: CustomPaint(painter: _VictoryEmblemPainter()),
              ),
              const SizedBox(height: 5),
              Text(
                title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _victoryCream,
                  fontFamily: 'Fraunces',
                  fontSize: 30,
                  height: 1.05,
                  letterSpacing: -.6,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                reason,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _victoryMint,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
      ),
      if (onShare != null) Positioned(
        top: 1, left: 1,
        child: IconButton(onPressed: onShare, tooltip: 'Share game',
          color: _victoryMuted, icon: const Icon(Icons.share_outlined, size: 21)),
      ),
      Positioned(
        top: 1,
        right: 1,
        child: IconButton(
          onPressed: onClose,
          color: _victoryMuted,
          icon: const Icon(Icons.close_rounded, size: 21),
          tooltip: 'Close result',
        ),
      ),
    ],
  );
}

/// Small, native castle-and-crown emblem, with antique gold linework and a
/// quiet green halo. Decorative only; never obscures the result content.
class _VictoryEmblemPainter extends CustomPainter {
  const _VictoryEmblemPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 76, size.height / 48);
    final halo = const Rect.fromLTWH(10, 0, 56, 48);
    canvas.drawOval(
      halo,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x3045BB8B), Color(0x0045BB8B)],
        ).createShader(halo),
    );

    // Castle silhouettes sit in the background rather than forming a poster.
    final castle = Path()
      ..moveTo(6, 41)
      ..lineTo(6, 25)
      ..lineTo(9, 25)
      ..lineTo(9, 29)
      ..lineTo(12, 29)
      ..lineTo(12, 25)
      ..lineTo(15, 25)
      ..lineTo(15, 30)
      ..lineTo(19, 30)
      ..lineTo(19, 20)
      ..lineTo(23, 16)
      ..lineTo(27, 20)
      ..lineTo(27, 41)
      ..close();
    final silhouette = Paint()..color = const Color(0xFF234C43);
    canvas.drawPath(castle, silhouette);
    canvas.save();
    canvas.translate(76, 0);
    canvas.scale(-1, 1);
    canvas.drawPath(castle, silhouette);
    canvas.restore();

    final crown = Path()
      ..moveTo(19, 13)
      ..lineTo(29, 22)
      ..lineTo(38, 6)
      ..lineTo(47, 22)
      ..lineTo(57, 13)
      ..lineTo(52, 34)
      ..lineTo(24, 34)
      ..close();
    final rect = const Rect.fromLTWH(19, 6, 38, 35);
    canvas.drawPath(
      crown,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFFFFEBC0), Color(0xFFE5B753), Color(0xFF986B27)],
        ).createShader(rect),
    );
    canvas.drawPath(
      crown,
      Paint()
        ..color = const Color(0xFFFFEDB9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .9,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(23, 35, 30, 4),
        const Radius.circular(1.5),
      ),
      Paint()..color = const Color(0xFFDCA94E),
    );
    final gem = Path()
      ..moveTo(38, 23)
      ..lineTo(43, 27)
      ..lineTo(38, 32)
      ..lineTo(33, 27)
      ..close();
    canvas.drawPath(gem, Paint()..color = const Color(0xFF267557));
    canvas.drawPath(
      gem,
      Paint()
        ..color = const Color(0xFFB8EBC7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = .65,
    );
    final details = Paint()..color = const Color(0xFFD7B66B);
    for (final point in [
      const Offset(12, 11),
      const Offset(64, 12),
      const Offset(38, 3),
    ]) {
      canvas.drawCircle(point, 1.2, details);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _VictoryEmblemPainter oldDelegate) => false;
}

class _VictoryPlayer extends StatelessWidget {
  final String name, countryCode;
  final VoidCallback? onTap;
  final String? avatarUrl, ratingText;
  final Widget? avatar, relicBadge;
  final bool isAi, won, large, square;
  const _VictoryPlayer({
    required this.name,
    this.onTap,
    required this.countryCode,
    this.avatarUrl,
    this.avatar,
    this.relicBadge,
    this.ratingText,
    required this.isAi,
    required this.won,
    this.large = false,
    this.square = false,
  });

  @override
  Widget build(BuildContext context) {
    final hasFlag = countryCode.isNotEmpty && countryCode.toUpperCase() != 'UN';
    final fallback = Icon(
      isAi ? Icons.smart_toy_outlined : Icons.person_outline,
      size: 30,
      color: _victoryCream,
    );
    final content = Column(
      children: [
        Container(
          width: large ? 82 : 55, height: large ? 82 : 55,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: const Color(0xFF224943),
            shape: square ? BoxShape.rectangle : BoxShape.circle,
            borderRadius: square ? BorderRadius.circular(12) : null,
            border: Border.all(color: won ? _victoryMint : _victoryGold, width: 2),
          ),
          child: ClipRRect(borderRadius: BorderRadius.circular(square ? 9 : 42), child: avatar ??
              (avatarUrl != null && avatarUrl!.isNotEmpty
                ? Image.network(avatarUrl!, fit: BoxFit.cover,
                    frameBuilder: (_, child, frame, sync) => sync || frame != null ? child : Center(child: fallback),
                    errorBuilder: (_, _, _) => Center(child: fallback))
                : Center(child: fallback))),
        ),
        const SizedBox(height: 5),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Text(name,
            maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center,
            style: TextStyle(fontSize: large ? 13.5 : 11.5, height: 1.1, color: _victoryCream, fontWeight: FontWeight.w800))),
          if (hasFlag) ...[
            const SizedBox(width: 4),
            CountryFlagWidget(countryCode: countryCode, width: 18, height: 12),
          ],
          if (relicBadge != null) ...[const SizedBox(width: 4), relicBadge!],
        ]),
        if (ratingText != null || isAi)
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 4,
            children: [
              if (ratingText != null)
                Text(
                  ratingText!,
                  style: const TextStyle(
                    fontSize: 10.5,
                    height: 1.1,
                    color: _victoryMuted,
                  ),
                ),
              if (isAi)
                const Text(
                  'AI',
                  style: TextStyle(
                    fontSize: 10,
                    height: 1.1,
                    color: _victoryMint,
                    fontWeight: FontWeight.w800,
                  ),
                ),
            ],
          ),
      ],
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: 'Open $name profile',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: content,
      ),
    );
  }
}

class _VictoryReward extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  final bool reduce;
  const _VictoryReward({
    required this.label,
    required this.value,
    required this.color,
    required this.reduce,
  });

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 10),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: _victoryBorder),
      color: _victoryPanel,
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (label == 'XP')
            const Icon(Icons.bolt_rounded, color: _victoryMint, size: 22)
          else
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFFFFE8B5),
                    Color(0xFFE4A83D),
                    Color(0xFF90601C),
                  ],
                ),
                border: Border.all(color: _victoryGold, width: 1),
              ),
              child: const Icon(
                Icons.star_rounded,
                color: Color(0xFFFFF2CE),
                size: 16,
              ),
            ),
          const SizedBox(width: 5),
          _RewardNumber(
            label: label,
            value: value,
            color: color,
            reduce: reduce,
            fontSize: 18.5,
          ),
        ],
      ),
    ),
  );
}

class _KingdomUnlockBanner extends StatelessWidget {
  final PostGameResultData data;
  const _KingdomUnlockBanner({required this.data});

  @override
  Widget build(BuildContext context) {
    final next = data.unlockedOpponentName;
    final name = next ?? data.unlockedArmyName!;
    final hasArtwork = data.unlockArtwork != null;
    return Container(
      key: const ValueKey('kingdom-unlock-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _victoryBorder),
        gradient: const LinearGradient(
          colors: [_victoryPanel, Color(0xFF1B4037)],
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(
                  children: [
                    const Icon(
                      Icons.lock_open_rounded,
                      color: _victoryGold,
                      size: 15,
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        next != null
                            ? 'NEXT OPPONENT UNLOCKED'
                            : 'ARMY UNLOCKED',
                        style: const TextStyle(
                          color: _victoryGold,
                          fontWeight: FontWeight.w800,
                          fontSize: 10,
                          letterSpacing: .7,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _victoryCream,
                    fontFamily: 'Fraunces',
                    fontWeight: FontWeight.w800,
                    fontSize: 21,
                    height: 1.1,
                  ),
                ),
                if (next != null && data.unlockedOpponentRating != null)
                  Text(
                    '${data.unlockedOpponentRating} Elo',
                    style: const TextStyle(
                      color: _victoryMuted,
                      fontSize: 12,
                      height: 1.25,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (next != null && data.unlockedArmyName != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: Text.rich(
                      TextSpan(
                        style: const TextStyle(
                          color: _victoryMuted,
                          fontSize: 10,
                          height: 1.2,
                        ),
                        children: [
                          const TextSpan(
                            text: 'ARMY UNLOCKED · ',
                            style: TextStyle(
                              color: _victoryGold,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          TextSpan(text: data.unlockedArmyName!),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (hasArtwork) ...[
            const SizedBox(width: 8),
            SizedBox(
              key: const ValueKey('kingdom-unlock-portrait'),
              width: 76,
              height: 76,
              child: FittedBox(fit: BoxFit.contain, child: data.unlockArtwork),
            ),
          ],
        ],
      ),
    );
  }
}

class _VictoryAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  const _VictoryAction({
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    excludeSemantics: true,
    onTap: onPressed,
    child: InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 48),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 4),
          child: Column(
            children: [
              Icon(icon, color: _victoryCream, size: 20),
              const SizedBox(height: 3),
              Text(
                label,
                maxLines: 2,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: _victoryCream,
                  fontSize: 10.5,
                  letterSpacing: -.2,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _RatingTransition extends StatelessWidget {
  final int before, after;
  final String? category;
  final bool reduce;
  final bool victoryStyle;
  const _RatingTransition({
    required this.before,
    required this.after,
    required this.reduce,
    this.category,
    this.victoryStyle = false,
  });
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final delta = after - before;
    final dark = victoryStyle || s.brightness == Brightness.dark;
    final color = delta > 0
        ? (dark ? const Color(0xFF62E5AD) : const Color(0xFF24704F))
        : delta < 0
        ? (dark ? const Color(0xFFE56873) : const Color(0xFFA12C39))
        : victoryStyle
        ? _victoryMuted
        : s.onSurfaceVariant;
    return Column(
      children: [
        Text(
          category == null ? 'OVERALL ELO' : '${category!.toUpperCase()} ELO',
          style: TextStyle(
            color: victoryStyle ? _victoryMuted : s.onSurfaceVariant,
            fontSize: 10,
            letterSpacing: 1,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 3),
        TweenAnimationBuilder<double>(
          tween: Tween(
            begin: reduce ? after.toDouble() : before.toDouble(),
            end: after.toDouble(),
          ),
          duration: reduce ? Duration.zero : const Duration(milliseconds: 650),
          curve: Curves.easeOutCubic,
          builder: (_, value, _) => Text(
            '$before → ${value.round()}',
            style: TextStyle(
              color: victoryStyle ? _victoryCream : null,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        if (delta != 0)
          Text(
            delta > 0 ? '+$delta' : '−${delta.abs()}',
            style: TextStyle(color: color, fontWeight: FontWeight.w800),
          ),
        if (delta == 0)
          Text('Unchanged', style: TextStyle(color: color, fontSize: 12)),
      ],
    );
  }
}

class _RewardNumber extends StatelessWidget {
  final double fontSize;
  final String label;
  final int value;
  final Color color;
  final bool reduce;
  const _RewardNumber({
    required this.label,
    required this.value,
    required this.color,
    required this.reduce,
    this.fontSize = 20,
  });
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: reduce ? value.toDouble() : 0, end: value.toDouble()),
    duration: reduce ? Duration.zero : const Duration(milliseconds: 600),
    curve: Curves.easeOutCubic,
    builder: (_, n, _) => Text(
      '+${n.round()} $label',
      style: TextStyle(
        color: color,
        fontSize: fontSize,
        height: 1.12,
        fontWeight: FontWeight.w800,
      ),
    ),
  );
}

class _ResultPlayerCell extends StatelessWidget {
  final String name, countryCode;
  final VoidCallback? onTap;
  final Widget? avatar, relicBadge;
  final String? avatarUrl, ratingText;
  final bool isAi;
  const _ResultPlayerCell({
    required this.name,
    this.onTap,
    required this.countryCode,
    this.avatar,
    this.relicBadge,
    this.avatarUrl,
    this.ratingText,
    required this.isAi,
  });
  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final content = Column(
      children: [
        avatar ??
            SquareAvatar(
              radius: 23,
              backgroundColor: s.surfaceContainerHighest,
              child: avatarUrl != null && avatarUrl!.isNotEmpty
                  ? ClipRRect(borderRadius: BorderRadius.circular(4),
                      child: Image.network(
                        avatarUrl!,
                        width: 46,
                        height: 46,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => Icon(
                          isAi
                              ? Icons.smart_toy_outlined
                              : Icons.person_outline,
                          color: s.onSurface,
                        ),
                      ),
                    )
                  : Icon(
                      isAi ? Icons.smart_toy_outlined : Icons.person_outline,
                      color: s.onSurface,
                    ),
            ),
        const SizedBox(height: 5),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Flexible(child: Text(name, maxLines: 2, overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800))),
          const SizedBox(width: 4),
          CountryFlagWidget(countryCode: countryCode, width: 14, height: 10),
          if (relicBadge != null) ...[const SizedBox(width: 4), relicBadge!],
        ]),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (ratingText != null)
              Text(
                ratingText!,
                style: TextStyle(fontSize: 10, color: s.onSurfaceVariant),
              ),
            if (isAi)
              Text(
                'AI',
                style: TextStyle(
                  color: s.primary,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                ),
              ),
          ],
        ),
      ],
    );
    if (onTap == null) return content;
    return Semantics(
      button: true,
      label: 'Open $name profile',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: content,
      ),
    );
  }
}

/// Original, lightweight geometric chess crown artwork; no bitmap animation or external assets.
class _OutcomeArtwork extends CustomPainter {
  final Color accent, gold;
  final bool victory, draw, abort;
  const _OutcomeArtwork({
    required this.accent,
    required this.gold,
    required this.victory,
    required this.draw,
    required this.abort,
  });
  @override
  void paint(Canvas c, Size size) {
    c.save();
    c.scale(size.width / 94, size.height / 74);
    final p = Paint()..color = accent.withValues(alpha: .14);
    c.drawOval(const Rect.fromLTWH(7, 4, 80, 65), p);
    if (abort) {
      c.drawCircle(
        const Offset(47, 35),
        20,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3,
      );
      c.drawLine(
        const Offset(34, 22),
        const Offset(60, 48),
        Paint()
          ..color = accent
          ..strokeWidth = 3,
      );
    } else if (draw) {
      for (final x in [18.0, 50.0]) {
        final path = Path()
          ..moveTo(x, 55)
          ..lineTo(x + 4, 47)
          ..lineTo(x + 8, 27)
          ..lineTo(x + 4, 23)
          ..lineTo(x + 4, 18)
          ..lineTo(x + 24, 18)
          ..lineTo(x + 24, 23)
          ..lineTo(x + 20, 27)
          ..lineTo(x + 24, 47)
          ..lineTo(x + 28, 55)
          ..close();
        c.drawPath(path, Paint()..color = accent.withValues(alpha: .65));
      }
    } else {
      final path = Path()
        ..moveTo(17, 22)
        ..lineTo(31, 33)
        ..lineTo(47, 10)
        ..lineTo(63, 33)
        ..lineTo(77, 22)
        ..lineTo(68, 53)
        ..lineTo(26, 53)
        ..close();
      c.drawPath(
        path,
        Paint()..color = (victory ? gold : accent).withValues(alpha: .85),
      );
      c.drawPath(
        path,
        Paint()
          ..color = (victory ? accent : accent.withValues(alpha: .7))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      c.drawRRect(
        RRect.fromRectAndRadius(
          const Rect.fromLTWH(25, 56, 44, 6),
          const Radius.circular(2),
        ),
        Paint()..color = (victory ? gold : accent),
      );
      if (victory) {
        for (final pt in [
          const Offset(10, 15),
          const Offset(83, 12),
          const Offset(8, 49),
          const Offset(87, 47),
        ]) {
          c.drawCircle(pt, 2, Paint()..color = gold.withValues(alpha: .7));
        }
      } else {
        c.drawPath(
          Path()
            ..moveTo(49, 20)
            ..lineTo(42, 36)
            ..lineTo(53, 40)
            ..lineTo(45, 53),
          Paint()
            ..color = const Color(0xFF081419)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.7,
        );
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant _OutcomeArtwork old) =>
      old.accent != accent ||
      old.gold != gold ||
      old.victory != victory ||
      old.draw != draw ||
      old.abort != abort;
}
