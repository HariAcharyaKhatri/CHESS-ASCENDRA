import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'country_flag_widget.dart';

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
  if (r.contains('readiness') || r == 'aborted_by_player' ||
      r == 'aborted_timeout' || r == 'disconnect_abort' ||
      r == 'aborted_agreement') {
    return 'Game aborted before play began';
  }
  if (isAbort || r.contains('abort')) return 'Game aborted. No rating change.';
  if (isDraw && (r.contains('timeout') || r.contains('time')) && r.contains('insufficient')) {
    return 'Draw on time · insufficient mating material';
  }
  if (r.contains('checkmate') || r == 'mate') {
    return neutral ? 'Checkmate' : isWin ? 'You won by checkmate' : 'You lost by checkmate';
  }
  if (r.contains('timeout') || r.contains('time')) {
    return isDraw ? 'Draw on time' : neutral ? 'Time expired' : isWin ? 'You won on time' : 'You lost on time';
  }
  if (r.contains('resign')) {
    return neutral ? 'Resignation' : isWin ? 'Your opponent resigned' : 'You resigned';
  }
  if (r.contains('disconnect')) {
    return neutral ? 'Disconnection' : isWin ? 'Opponent disconnected' : 'Lost due to disconnection';
  }
  if (r.contains('stalemate')) return 'Draw by stalemate';
  if (r.contains('repetition') || r.contains('threefold') || r.contains('fivefold')) return 'Draw by repetition';
  if (r.contains('insufficient')) return 'Draw by insufficient material';
  if (r.contains('50') || r.contains('75') || r.contains('fifty')) return 'Draw by move rule';
  if (isDraw || r.contains('agreement')) return 'Draw by agreement';
  return 'Game completed';
}

/// Structured data: unconfirmed ratings and rewards never render as an award.
class PostGameResultData {
  final String title, score, terminationReason, matchClassification;
  final String whiteName, blackName, whiteFlag, blackFlag, whiteCountryCode, blackCountryCode;
  final String? whiteAvatarUrl, blackAvatarUrl, whiteRatingText, blackRatingText;
  final Widget? whiteAvatar, blackAvatar, unlockArtwork;
  final bool opponentIsAi, whiteIsAi, blackIsAi, isAbort, isCampaign, neutral, reducedMotion;
  final bool? isVictory, isDraw;
  final int? ratingBefore, ratingAfter;
  final int xpAwarded, apAwarded;
  final bool ratingPending;
  final String? openingName, durationText, unlockedArmyName, unlockedOpponentName;
  final double? progression;
  final String? progressionLabel;
  final int totalMoves;
  final String pgn;

  const PostGameResultData({
    required this.title, required this.score, required this.terminationReason,
    required this.matchClassification, required this.whiteName, required this.blackName,
    this.whiteFlag = '🏳️', this.blackFlag = '🏳️',
    this.whiteCountryCode = 'UN', this.blackCountryCode = 'UN',
    this.whiteAvatarUrl, this.blackAvatarUrl, this.whiteAvatar, this.blackAvatar,
    this.whiteRatingText, this.blackRatingText, this.opponentIsAi = false,
    this.whiteIsAi = false, this.blackIsAi = false,
    this.isVictory, this.isDraw, this.isAbort = false, this.neutral = false,
    this.isCampaign = false, this.reducedMotion = false,
    this.ratingBefore, this.ratingAfter, this.ratingPending = false,
    this.xpAwarded = 0, this.apAwarded = 0, this.openingName,
    required this.totalMoves, this.durationText, required this.pgn,
    this.unlockedArmyName, this.unlockedOpponentName, this.unlockArtwork,
    this.progression, this.progressionLabel,
  });
}

Future<void> showPostGameResultModal(
  BuildContext context, {
  required PostGameResultData data,
  required VoidCallback onGameReview,
  VoidCallback? onRematch,
  String rematchLabel = 'Rematch',
  required VoidCallback onNewGame,
  required VoidCallback onReturnHome,
  VoidCallback? onViewOpponentProfile,
  VoidCallback? onContinue,
  String continueLabel = 'Continue',
  bool skipAnimation = false,
}) {
  final reduce = skipAnimation || data.reducedMotion || MediaQuery.maybeOf(context)?.disableAnimations == true;
  return showDialog<void>(
    context: context,
    animationStyle: reduce ? AnimationStyle.noAnimation : null,
    barrierColor: Colors.black.withValues(alpha: 0.48),
    builder: (ctx) {
      final s = Theme.of(ctx).colorScheme;
      final draw = data.isDraw ?? data.title.toLowerCase().contains('draw');
      final abort = data.isAbort || data.title.toLowerCase().contains('abort');
      final victory = !draw && !abort && (data.isVictory ?? data.title.toLowerCase().contains('vict'));
      final positive = victory || data.neutral;
      final accent = abort || draw ? s.onSurfaceVariant : positive
          ? (s.brightness == Brightness.dark ? const Color(0xFF62E5AD) : const Color(0xFF24704F))
          : (s.brightness == Brightness.dark ? const Color(0xFFE56873) : const Color(0xFFA12C39));
      final gold = s.brightness == Brightness.dark ? const Color(0xFFD9B76C) : const Color(0xFF806018);
      final hasUnlock = data.unlockedArmyName != null || data.unlockedOpponentName != null;
      final hasRating = !abort && data.ratingBefore != null && data.ratingAfter != null;
      final score = abort ? '—' : data.score == '1/2-1/2' ? '½ – ½' : data.score.replaceAll('-', ' – ');
      void run(VoidCallback cb) { Navigator.pop(ctx); cb(); }
      final body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(alignment: Alignment.centerRight, child: IconButton(
            onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded), tooltip: 'Close result')),
          Center(child: SizedBox(width: 94, height: 74, child: CustomPaint(
            painter: _OutcomeArtwork(accent: accent, gold: gold, victory: positive, draw: draw, abort: abort)))),
          Text(data.title, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 28, height: 1.15, fontWeight: FontWeight.w800, color: accent)),
          const SizedBox(height: 5),
          Text(data.terminationReason, textAlign: TextAlign.center,
            style: TextStyle(color: s.onSurfaceVariant, fontSize: 13)),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: _ResultPlayerCell(name: data.whiteName, countryCode: data.whiteCountryCode,
              avatar: data.whiteAvatar, avatarUrl: data.whiteAvatarUrl,
              ratingText: data.whiteRatingText, isAi: data.whiteIsAi)),
            Padding(padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Text(score, style: TextStyle(fontSize: 23, fontWeight: FontWeight.w900,
                color: s.onSurface, fontFeatures: const [FontFeature.tabularFigures()]))),
            Expanded(child: _ResultPlayerCell(name: data.blackName, countryCode: data.blackCountryCode,
              avatar: data.blackAvatar, avatarUrl: data.blackAvatarUrl,
              ratingText: data.blackRatingText, isAi: data.blackIsAi || (data.opponentIsAi && !data.whiteIsAi))),
          ]),
          const SizedBox(height: 12),
          Wrap(alignment: WrapAlignment.center, spacing: 9, runSpacing: 5,
            children: [
              Text('${data.totalMoves} moves', style: TextStyle(color: s.onSurfaceVariant, fontSize: 11)),
              Text(data.matchClassification, style: TextStyle(color: s.onSurfaceVariant, fontSize: 11)),
              if (data.durationText != null) Text(data.durationText!, style: TextStyle(color: s.onSurfaceVariant, fontSize: 11)),
              if (data.openingName != null && data.openingName!.isNotEmpty)
                Text(data.openingName!, style: TextStyle(color: s.onSurfaceVariant, fontSize: 11)),
            ]),
          if (hasRating || data.ratingPending || (!abort && (data.xpAwarded > 0 || data.apAwarded > 0))) ...[
            const Divider(height: 25),
            if (hasRating)
              _RatingTransition(before: data.ratingBefore!, after: data.ratingAfter!, reduce: reduce)
            else if (data.ratingPending && !abort)
              Text('Rating pending', textAlign: TextAlign.center, style: TextStyle(color: s.onSurfaceVariant)),
            if (!abort && (data.xpAwarded > 0 || data.apAwarded > 0))
              Wrap(alignment: WrapAlignment.center, spacing: 26, runSpacing: 10, children: [
                if (data.xpAwarded > 0) _RewardNumber(label: 'XP', value: data.xpAwarded, color: accent, reduce: reduce),
                if (data.apAwarded > 0) _RewardNumber(label: 'AP', value: data.apAwarded, color: gold, reduce: reduce),
              ]),
          ],
          if (!abort && (hasUnlock || data.progression != null)) ...[
            const Divider(height: 24),
            if (hasUnlock)
              Row(children: [
                if (data.unlockArtwork != null) ...[data.unlockArtwork!, const SizedBox(width: 12)],
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('KINGDOM UNLOCKED', style: TextStyle(fontSize: 10, letterSpacing: 1, color: gold, fontWeight: FontWeight.w800)),
                  if (data.unlockedArmyName != null) Text(data.unlockedArmyName!, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  if (data.unlockedOpponentName != null) Text('Next: ${data.unlockedOpponentName}', style: TextStyle(color: s.onSurfaceVariant)),
                ])),
              ]),
            if (data.progression != null) ...[
              const SizedBox(height: 10),
              Text(data.progressionLabel ?? 'Kingdom progress', style: TextStyle(color: s.onSurfaceVariant, fontSize: 11)),
              const SizedBox(height: 6),
              TweenAnimationBuilder<double>(tween: Tween(begin: reduce ? data.progression! : 0, end: data.progression!),
                duration: reduce ? Duration.zero : const Duration(milliseconds: 450),
                builder: (_, v, _) => LinearProgressIndicator(value: v.clamp(0.0, 1.0).toDouble(), color: gold)),
            ],
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            icon: Icon(data.isCampaign && onContinue != null ? Icons.arrow_forward_rounded : Icons.auto_graph_rounded),
            label: Text(data.isCampaign && onContinue != null ? continueLabel : abort ? 'New Game' : 'Game Review'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => run(data.isCampaign && onContinue != null ? onContinue : abort ? onNewGame : onGameReview)),
          const SizedBox(height: 8),
          Wrap(spacing: 10, runSpacing: 4, alignment: WrapAlignment.center, children: [
            if (data.isCampaign && !abort) OutlinedButton(onPressed: () => run(onGameReview), child: const Text('Game Review')),
            if (!abort && onRematch != null)
              OutlinedButton(onPressed: () => run(onRematch), child: Text(rematchLabel)),
            if (!data.isCampaign && !abort)
              OutlinedButton(onPressed: () => run(onNewGame), child: const Text('New Game')),
            TextButton(onPressed: () => run(onReturnHome), child: const Text('Home')),
          ]),
          if (!abort && data.pgn.isNotEmpty)
            Wrap(alignment: WrapAlignment.center, children: [
              TextButton.icon(icon: const Icon(Icons.copy, size: 15), label: const Text('Copy PGN'),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: data.pgn));
                  ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('PGN copied')));
                }),
              if (onViewOpponentProfile != null)
                TextButton(onPressed: () => run(onViewOpponentProfile), child: const Text('Opponent')),
            ]),
        ],
      );
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
        backgroundColor: s.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 410, maxHeight: MediaQuery.sizeOf(ctx).height * 0.86),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
            child: TweenAnimationBuilder<double>(tween: Tween(begin: reduce ? 1 : .94, end: 1),
              duration: reduce ? Duration.zero : const Duration(milliseconds: 260),
              curve: Curves.easeOutCubic,
              child: body,
              builder: (_, value, child) => Transform.scale(scale: value, child: child)),
          ),
        ),
      );
    },
  );
}

class _RatingTransition extends StatelessWidget {
  final int before, after;
  final bool reduce;
  const _RatingTransition({required this.before, required this.after, required this.reduce});
  @override Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final delta = after - before;
    final color = delta > 0 ? (s.brightness == Brightness.dark ? const Color(0xFF62E5AD) : const Color(0xFF24704F))
      : delta < 0 ? (s.brightness == Brightness.dark ? const Color(0xFFE56873) : const Color(0xFFA12C39)) : s.onSurfaceVariant;
    return Column(children: [
      Text('OVERALL ELO', style: TextStyle(color: s.onSurfaceVariant, fontSize: 10, letterSpacing: 1, fontWeight: FontWeight.w700)),
      const SizedBox(height: 3),
      TweenAnimationBuilder<double>(tween: Tween(begin: reduce ? after.toDouble() : before.toDouble(), end: after.toDouble()),
        duration: reduce ? Duration.zero : const Duration(milliseconds: 450),
        builder: (_, value, _) => Text('$before → ${value.round()}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, fontFeatures: [FontFeature.tabularFigures()]))),
      if (delta != 0) Text(delta > 0 ? '+$delta' : '−${delta.abs()}', style: TextStyle(color: color, fontWeight: FontWeight.w800)),
      if (delta == 0) Text('Unchanged', style: TextStyle(color: color, fontSize: 12)),
    ]);
  }
}
class _RewardNumber extends StatelessWidget {
  final String label; final int value; final Color color; final bool reduce;
  const _RewardNumber({required this.label, required this.value, required this.color, required this.reduce});
  @override Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: reduce ? value.toDouble() : 0, end: value.toDouble()),
    duration: reduce ? Duration.zero : const Duration(milliseconds: 420),
    builder: (_, n, _) => Text('+${n.round()} $label', style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w800)));
}
class _ResultPlayerCell extends StatelessWidget {
  final String name, countryCode;
  final Widget? avatar;
  final String? avatarUrl, ratingText;
  final bool isAi;
  const _ResultPlayerCell({required this.name, required this.countryCode, this.avatar, this.avatarUrl, this.ratingText, required this.isAi});
  @override Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Column(children: [
      avatar ?? CircleAvatar(radius: 23, backgroundColor: s.surfaceContainerHighest,
        child: avatarUrl != null && avatarUrl!.isNotEmpty
          ? ClipOval(child: Image.network(avatarUrl!, width: 46, height: 46, fit: BoxFit.cover, errorBuilder: (_, _, _) => Icon(isAi ? Icons.smart_toy_outlined : Icons.person_outline, color: s.onSurface)))
          : Icon(isAi ? Icons.smart_toy_outlined : Icons.person_outline, color: s.onSurface)),
      const SizedBox(height: 5),
      Text(name, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
      Wrap(alignment: WrapAlignment.center, spacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        CountryFlagWidget(countryCode: countryCode, width: 14, height: 10),
        if (ratingText != null) Text(ratingText!, style: TextStyle(fontSize: 10, color: s.onSurfaceVariant)),
        if (isAi) Text('AI', style: TextStyle(color: s.primary, fontSize: 10, fontWeight: FontWeight.w800)),
      ]),
    ]);
  }
}

/// Original, lightweight geometric chess crown artwork; no bitmap animation or external assets.
class _OutcomeArtwork extends CustomPainter {
  final Color accent, gold; final bool victory, draw, abort;
  const _OutcomeArtwork({required this.accent, required this.gold, required this.victory, required this.draw, required this.abort});
  @override void paint(Canvas c, Size size) {
    c.save(); c.scale(size.width / 94, size.height / 74);
    final p = Paint()..color = accent.withValues(alpha: .14);
    c.drawOval(const Rect.fromLTWH(7, 4, 80, 65), p);
    if (abort) {
      c.drawCircle(const Offset(47, 35), 20, Paint()..color=accent..style=PaintingStyle.stroke..strokeWidth=3);
      c.drawLine(const Offset(34,22), const Offset(60,48), Paint()..color=accent..strokeWidth=3);
    } else if (draw) {
      for (final x in [18.0, 50.0]) {
        final path = Path()..moveTo(x, 55)..lineTo(x+4, 47)..lineTo(x+8, 27)..lineTo(x+4, 23)..lineTo(x+4, 18)..lineTo(x+24,18)..lineTo(x+24,23)..lineTo(x+20,27)..lineTo(x+24,47)..lineTo(x+28,55)..close();
        c.drawPath(path, Paint()..color=accent.withValues(alpha: .65));
      }
    } else {
      final path = Path()..moveTo(17,22)..lineTo(31,33)..lineTo(47,10)..lineTo(63,33)..lineTo(77,22)..lineTo(68,53)..lineTo(26,53)..close();
      c.drawPath(path, Paint()..color=(victory ? gold : accent).withValues(alpha: .85));
      c.drawPath(path, Paint()..color=(victory ? accent : accent.withValues(alpha: .7))..style=PaintingStyle.stroke..strokeWidth=1.4);
      c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(25,56,44,6), const Radius.circular(2)), Paint()..color=(victory ? gold : accent));
      if (victory) {
        for (final pt in [const Offset(10,15), const Offset(83,12), const Offset(8,49), const Offset(87,47)]) { c.drawCircle(pt, 2, Paint()..color=gold.withValues(alpha:.7)); }
      } else {
        c.drawPath(Path()..moveTo(49,20)..lineTo(42,36)..lineTo(53,40)..lineTo(45,53), Paint()..color=const Color(0xFF081419)..style=PaintingStyle.stroke..strokeWidth=2.7);
      }
    }
    c.restore();
  }
  @override bool shouldRepaint(covariant _OutcomeArtwork old) => old.accent != accent || old.gold != gold || old.victory != victory || old.draw != draw || old.abort != abort;
}
