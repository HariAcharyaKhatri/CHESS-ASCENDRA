import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/app_theme.dart';
import 'country_flag_widget.dart';

String formatTerminationReason(
  String rawReason, {
  required bool isDraw,
  required bool isWin,
  bool isAbort = false,
}) {
  final r = rawReason.toLowerCase();
  if (isAbort || r.contains('abort') || r.contains('readiness')) {
    return 'Game aborted before play began';
  }
  if (r.contains('checkmate') || r == 'mate') {
    return isWin ? 'You won by checkmate' : 'You lost by checkmate';
  }
  if (r.contains('timeout') || r.contains('time')) {
    return isWin ? 'You won on time' : 'You lost on time';
  }
  if (r.contains('resign')) {
    return isWin ? 'Your opponent resigned' : 'You resigned';
  }
  if (r.contains('disconnect')) {
    return isWin ? 'Opponent disconnected' : 'Lost due to disconnection';
  }
  if (r.contains('stalemate')) return 'Draw by stalemate';
  if (r.contains('repetition') || r.contains('threefold') || r.contains('fivefold')) {
    return 'Draw by repetition';
  }
  if (r.contains('insufficient')) return 'Draw by insufficient material';
  if (r.contains('50') || r.contains('75') || r.contains('fifty')) return 'Draw by move rule';
  if (isDraw || r.contains('agreement')) return 'Draw by agreement';
  return 'Game completed';
}

class PostGameResultData {
  final String title; // Victory / Defeat / Draw / Aborted
  final String score; // 1-0 / 0-1 / 1/2-1/2
  final String terminationReason;
  final String matchClassification;
  final String whiteName;
  final String blackName;
  final String whiteFlag;
  final String blackFlag;
  final String whiteCountryCode;
  final String blackCountryCode;
  final String? whiteAvatarUrl;
  final String? blackAvatarUrl;
  final String? whiteRatingText;
  final String? blackRatingText;
  final bool opponentIsAi;
  final bool? isVictory;
  final bool? isDraw;
  final bool isAbort;
  final String? ratingLabel;
  final String? rewardSummary;
  final String? openingName;
  final int totalMoves;
  final String? durationText;
  final String pgn;
  final String? extraUnlockedBanner;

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
    this.whiteRatingText,
    this.blackRatingText,
    this.opponentIsAi = false,
    this.isVictory,
    this.isDraw,
    this.isAbort = false,
    this.ratingLabel,
    this.rewardSummary,
    this.openingName,
    required this.totalMoves,
    this.durationText,
    required this.pgn,
    this.extraUnlockedBanner,
  });
}

/// Phase 10 Obsidian & Emerald outcome-specific post-game result sheet.
/// Distinct Victory (emerald), Defeat (muted red — never green score!), Draw (slate), Abort (neutral).
Future<void> showPostGameResultModal(
  BuildContext context, {
  required PostGameResultData data,
  required VoidCallback onGameReview,
  required VoidCallback onRematch,
  required VoidCallback onNewGame,
  required VoidCallback onReturnHome,
  VoidCallback? onViewOpponentProfile,
}) {
  final draw = data.isDraw ?? data.title.toLowerCase().contains('draw');
  final abort = data.isAbort || data.title.toLowerCase().contains('abort');
  final victory = !draw && !abort && (data.isVictory ?? data.title.toLowerCase().contains('vict'));
  final accentColor = abort
      ? AscendraColors.slate
      : draw
          ? AscendraColors.ivory
          : victory
              ? AscendraColors.success
              : AscendraColors.danger;
  final icon = abort
      ? Icons.block_outlined
      : draw
          ? Icons.handshake_outlined
          : victory
              ? Icons.emoji_events_outlined
              : Icons.shield_outlined;

  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    backgroundColor: AscendraColors.surfaceDark,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accentColor.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: accentColor.withValues(alpha: 0.45)),
                    ),
                    child: Icon(icon, color: accentColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(data.title, style: AscendraTheme.serifStyle(ctx, fontSize: 22)),
                        Text(
                          data.terminationReason,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AscendraColors.slate),
                        ),
                      ],
                    ),
                  ),
                  if (data.opponentIsAi)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(
                        color: AscendraColors.mint.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: AscendraColors.mint.withValues(alpha: 0.45)),
                      ),
                      child: const Text('AI · Fixed', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: AscendraColors.mint)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accentColor.withValues(alpha: 0.16),
                      AscendraColors.cardElevatedDark,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: accentColor.withValues(alpha: 0.42)),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _ResultPlayerCell(
                            name: data.whiteName,
                            countryCode: data.whiteCountryCode,
                            avatarUrl: data.whiteAvatarUrl,
                            ratingText: data.whiteRatingText,
                            alignEnd: false,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            data.score.replaceAll('-', ' – '),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: accentColor,
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        Expanded(
                          child: _ResultPlayerCell(
                            name: data.blackName,
                            countryCode: data.blackCountryCode,
                            avatarUrl: data.blackAvatarUrl,
                            ratingText: data.blackRatingText,
                            alignEnd: true,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _MiniMeta('${data.totalMoves} ${data.totalMoves == 1 ? "move" : "moves"}'),
                        _MiniMeta(data.matchClassification),
                        if (data.durationText != null) _MiniMeta(data.durationText!),
                        if (data.openingName != null && data.openingName!.isNotEmpty) _MiniMeta(data.openingName!),
                      ],
                    ),
                  ],
                ),
              ),
              if (data.ratingLabel != null || (data.rewardSummary != null && data.rewardSummary!.isNotEmpty)) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    if (data.ratingLabel != null)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: AscendraColors.cardElevatedDark,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AscendraColors.borderDark),
                          ),
                          child: Column(
                            children: [
                              const Text('Rating', style: TextStyle(fontSize: 10.5, color: AscendraColors.slate)),
                              const SizedBox(height: 2),
                              Text(
                                data.ratingLabel!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (data.ratingLabel != null && data.rewardSummary != null && data.rewardSummary!.isNotEmpty)
                      const SizedBox(width: 8),
                    if (data.rewardSummary != null && data.rewardSummary!.isNotEmpty)
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: AscendraColors.cardElevatedDark,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AscendraColors.borderDark),
                          ),
                          child: Column(
                            children: [
                              const Text('Rewards', style: TextStyle(fontSize: 10.5, color: AscendraColors.slate)),
                              const SizedBox(height: 2),
                              Text(
                                data.rewardSummary!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: AscendraColors.gold),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (data.extraUnlockedBanner != null && data.extraUnlockedBanner!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AscendraColors.gold.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AscendraColors.gold.withValues(alpha: 0.5)),
                  ),
                  child: Text(data.extraUnlockedBanner!, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: AscendraColors.gold)),
                ),
              ],
              const SizedBox(height: 14),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AscendraColors.sageButton,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(46),
                ),
                icon: const Icon(Icons.auto_graph, size: 19),
                label: const Text('Game Review', style: TextStyle(fontWeight: FontWeight.w800)),
                onPressed: () {
                  Navigator.pop(ctx);
                  onGameReview();
                },
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.refresh, size: 17),
                      label: const Text('Rematch'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onRematch();
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      icon: const Icon(Icons.add_circle_outline, size: 17),
                      label: const Text('New Game'),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onNewGame();
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.copy, size: 15),
                    label: const Text('Copy PGN', style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: data.pgn));
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('PGN copied to clipboard')),
                      );
                    },
                  ),
                  if (onViewOpponentProfile != null)
                    TextButton.icon(
                      icon: const Icon(Icons.person_outline, size: 15),
                      label: const Text('Opponent', style: TextStyle(fontSize: 12)),
                      onPressed: () {
                        Navigator.pop(ctx);
                        onViewOpponentProfile();
                      },
                    ),
                  TextButton.icon(
                    icon: const Icon(Icons.home_outlined, size: 15),
                    label: const Text('Home', style: TextStyle(fontSize: 12)),
                    onPressed: () {
                      Navigator.pop(ctx);
                      onReturnHome();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _ResultPlayerCell extends StatelessWidget {
  final String name;
  final String countryCode;
  final String? avatarUrl;
  final String? ratingText;
  final bool alignEnd;

  const _ResultPlayerCell({
    required this.name,
    required this.countryCode,
    this.avatarUrl,
    this.ratingText,
    required this.alignEnd,
  });

  @override
  Widget build(BuildContext context) {
    final avatar = CircleAvatar(
      radius: 17,
      backgroundColor: AscendraColors.sageButton.withValues(alpha: 0.35),
      child: avatarUrl != null && avatarUrl!.isNotEmpty
          ? ClipOval(
              child: Image.network(
                avatarUrl!,
                width: 34,
                height: 34,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const Icon(Icons.person, size: 18, color: AscendraColors.ivory),
              ),
            )
          : const Icon(Icons.person, size: 18, color: AscendraColors.ivory),
    );
    final info = Expanded(
      child: Column(
        crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
            children: [
              if (!alignEnd) ...[
                CountryFlagWidget(countryCode: countryCode, width: 15, height: 11),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
                ),
              ),
              if (alignEnd) ...[
                const SizedBox(width: 4),
                CountryFlagWidget(countryCode: countryCode, width: 15, height: 11),
              ],
            ],
          ),
          if (ratingText != null)
            Text(
              ratingText!,
              style: const TextStyle(fontSize: 10.5, color: AscendraColors.slate, fontFeatures: [FontFeature.tabularFigures()]),
            ),
        ],
      ),
    );
    return Row(
      children: alignEnd ? [info, const SizedBox(width: 6), avatar] : [avatar, const SizedBox(width: 6), info],
    );
  }
}

class _MiniMeta extends StatelessWidget {
  final String text;
  const _MiniMeta(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: AscendraColors.navDark.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: AscendraColors.borderDark),
      ),
      child: Text(text, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AscendraColors.slate)),
    );
  }
}
