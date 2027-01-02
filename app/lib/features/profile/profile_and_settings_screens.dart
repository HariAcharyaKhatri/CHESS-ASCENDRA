import '../auth/skill_placement.dart';
import '../../shared/widgets/overall_rating_card.dart';
import 'dart:async';
import 'dart:convert';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../shared/widgets/form_field_caption.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../data/network/realtime_coordinator.dart';
import '../../domain/cosmetics/cosmetics_models.dart';
import '../../domain/models/username_validator.dart';
import '../../domain/models/country_catalog.dart';
import '../../shared/widgets/country_picker_sheet.dart';
import '../../domain/updates/app_update_service.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../shared/widgets/country_flag_widget.dart';
import '../../state/app_state.dart';
import '../armies/army_screens.dart';
import 'edit_profile_screen.dart';
import 'ratings_stats_screen.dart';
import 'settings_theme_picker.dart';
import '../legal/legal_documents_screen.dart';
import '../review/review_screen.dart';
import '../history/game_history_body.dart';
import '../settings/settings_screens.dart';
import '../updates/update_dialog.dart';
import '../voice/voice_settings_screen.dart';

/// Own player profile — Kingdom banner, live presence, bio, join date, Edit Profile,
/// and 6 tabs: Ratings, Games, Statistics, Friends, Awards, Kingdoms.
class ProfileScreen extends ConsumerStatefulWidget {
  final RealtimeCoordinator? realtime;
  const ProfileScreen({super.key, this.realtime});

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  List<Map<String, dynamic>> _friends = const [];

  @override
  void initState() {
    super.initState();
    Future.microtask(() async {
      unawaited(ref.read(appStateProvider.notifier).refreshServerProfile());
      await _loadFriends();
    });
  }

  Future<void> _loadFriends() async {
    final api = ref.read(appStateProvider.notifier).apiClient;
    try {
      final tok = await api.loadToken();
      if (tok == null || tok.isEmpty) return;
      final res = await api.getJson('/friends');
      final list = (res['friends'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      widget.realtime?.seedPresenceFromList(list);
      if (mounted) setState(() => _friends = list);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(appStateProvider.select((s) => s.username), (prev, next) {
      if (prev != next) unawaited(_loadFriends());
    });
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final api = ref.read(appStateProvider.notifier).apiClient;
    final relicProg = app.relicProgress(boot.config.relicTiers);
    final bgTheme = boot.config.themeFor(app.cosmetics.profileBackgroundId, highContrast: app.highContrast);
    final scheme = Theme.of(context).colorScheme;
    final wideTabRows = MediaQuery.textScalerOf(context).scale(11) > 15 ||
        MediaQuery.sizeOf(context).width < 310;
    final tabHeight = wideTabRows ? 134.0 : 52.0;
    final myPresence = widget.realtime?.myPresenceStatus ?? (app.backendOnline ? 'online' : 'offline');
    final presenceColor = myPresence == 'in_game'
        ? AscendraColors.gold
        : (myPresence == 'online'
            ? AscendraColors.success
            : (myPresence == 'reconnecting' ? AscendraColors.warning : scheme.onSurfaceVariant));
    final presenceText = switch (myPresence) {
      'in_game' => 'In Game',
      'online' => 'Online',
      'reconnecting' => 'Reconnecting…',
      _ => 'Offline',
    };
    final avUrl = app.isGuest
        ? null
        : api.avatarUrlForUser(api.authenticatedUserId, api.cachedAvatarVersion, thumb: false);

    return DefaultTabController(
      length: 6,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Profile'),
          actions: [
            IconButton(
              tooltip: 'Settings',
              icon: const Icon(Icons.settings_outlined),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsHomeScreen())),
            ),
          ],
        ),
        body: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [bgTheme.primaryColor, bgTheme.secondaryColor],
                        ),
                        borderRadius: BorderRadius.circular(AscendraRadii.xl),
                        border: Border.all(color: bgTheme.accentColor.withValues(alpha: 0.5)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Stack(
                                clipBehavior: Clip.none,
                                children: [
                                  PlayerAvatarWidget(
                                    resolver: boot.resolver,
                                    armyId: app.cosmetics.avatarArmyId,
                                    pieceColor: app.cosmetics.avatarPieceColor,
                                    pieceRole: app.cosmetics.avatarPieceRole,
                                    frameColor: bgTheme.accentColor,
                                    backdropColor: bgTheme.primaryColor,
                                    size: 50,
                                    avatarUrl: avUrl,
                                    displayName: app.username,
                                  ),
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 12,
                                      height: 12,
                                      decoration: BoxDecoration(
                                        color: presenceColor,
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.black54, width: 2),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            app.displayName.isNotEmpty ? app.displayName : app.username,
                                            softWrap: true,
                                            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                                          ),
                                        ),
                                      ],
                                    ),
                                    Wrap(spacing: 5, runSpacing: 2, children: [
                                      Text('@${app.username}', softWrap: true,
                                        style: const TextStyle(fontSize: 11, color: Color(0xFFDDE2EB))),
                                      Text(presenceText, style: const TextStyle(fontSize: 11, color: Color(0xFFDDE2EB))),
                                    ]),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Joined ${formatAccountJoinDate(app.accountCreatedAt)} · ${_friends.length} ${_friends.length == 1 ? 'friend' : 'friends'} · Lv ${app.playerLevel}',
                                      style: TextStyle(fontSize: 10.5, color: bgTheme.accentColor, fontWeight: FontWeight.w700),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (app.bio.trim().isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              app.bio.trim(),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12.5, color: Color(0xFFF2F5FA)),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 7),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              backgroundColor: scheme.primary.withValues(alpha: .15),
                              foregroundColor: scheme.brightness == Brightness.dark
                                  ? Color.lerp(scheme.primary, scheme.onSurface, .35) : scheme.primary,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                            ),
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            label: const Text('Edit Profile', textAlign: TextAlign.center),
                            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const EditProfileScreen())),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                            icon: const Icon(Icons.palette_outlined, size: 16),
                            label: const Text('Theme'),
                            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ThemePickerScreen())),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _ProfileTabHeaderDelegate(
                extent: tabHeight,
                twoRows: wideTabRows,
              ),
            ),
          ],
          body: TabBarView(
            children: [
              // Ratings tab
              ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  CompetitiveRatingGrid(ratings: app.ratings, peaks: app.highestRatings,
                    onCategory: (category) => Navigator.push(context, MaterialPageRoute(builder: (_) => RatingsStatsScreen(initialCategory: category)))),
                  const SizedBox(height: 10),
                  ProfilePanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Ranked record', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                    Text('Rated Human & AI games', style: TextStyle(fontSize: 10.5, color: scheme.onSurfaceVariant)),
                    if (app.competitiveStats.containsKey('games')) OverallCompetitiveRecord(stats: app.competitiveStats)
                    else Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Record unavailable', style: TextStyle(color: scheme.onSurfaceVariant))),
                  ])),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8), minimumSize: const Size(0, 44)),
                      icon: const Icon(Icons.show_chart_rounded, size: 17),
                      label: const Text('Rating history', textAlign: TextAlign.center),
                      onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RatingsStatsScreen())),
                    )),
                    const SizedBox(width: 8),
                    IconButton.outlined(
                      tooltip: 'Refresh profile',
                      icon: const Icon(Icons.refresh_rounded),
                      onPressed: () async {
                        final ok = await ref.read(appStateProvider.notifier).refreshServerProfile();
                        if (context.mounted && !ok) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not refresh. Showing last saved data.')));
                      },
                    ),
                  ]),
                ],
              ),
              // Games tab: complete paginated local + authenticated server history.
              GameHistoryBody(onReview: (entry) => Navigator.push(context,
                MaterialPageRoute(builder: (_) => GameReviewScreen(match: entry.match, playerSide: entry.playerSide)))),
              // Statistics tab
              ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  OnlineRecordCard(stats: app.onlineStats, byCategory: app.onlineStatsByCategory, bySide: app.onlineStatsBySide, legacyUnverifiedGames: app.legacyUnverifiedGames),
                  const SizedBox(height: 10),
                  ProfilePanel(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const Text('Kingdom achievements', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                    const SizedBox(height: 8),
                    Row(children: [
                      Expanded(child: _ProfileAchievement(icon: Icons.auto_awesome_rounded, label: 'Brilliant', value: '${app.brilliantMovesCount}')),
                      Expanded(child: _ProfileAchievement(icon: Icons.thumb_up_alt_outlined, label: 'Great', value: '${app.greatMovesCount}')),
                      Expanded(child: _ProfileAchievement(icon: Icons.emoji_events_outlined, label: 'Highest bot', value: app.highestDefeatedBotElo > 0 ? '${app.highestDefeatedBotElo} Elo' : '—')),
                    ]),
                    Divider(height: 12, color: scheme.outlineVariant),
                    Row(children: [
                      Expanded(child: _ProfileAchievement(icon: Icons.stars_outlined, label: 'AP balance', value: '${app.apBalance} AP')),
                      Expanded(child: _ProfileAchievement(icon: Icons.bolt_rounded, label: 'Total XP', value: '${app.totalXp} XP')),
                    ]),
                  ])),
                ],
              ),
              // Friends tab
              _friends.isEmpty
                  ? Center(child: Text('No friends yet.', style: TextStyle(color: scheme.onSurfaceVariant)))
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: _friends.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (_, i) {
                        final f = _friends[i];
                        final pr = widget.realtime?.presenceFor(
                              f['id']?.toString() ?? '',
                              fallbackOnline: f['online'] == true,
                              fallbackStatus: f['presenceStatus']?.toString(),
                            ) ??
                            PresenceInfo.fromMap(f);
                        return Card(
                          child: ListTile(
                            leading: Icon(Icons.circle, size: 10, color: pr.online ? AscendraColors.success : Colors.grey),
                            title: Text(f['displayName']?.toString() ?? f['username'].toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                            subtitle: Text('@${f['username']} • ${pr.status == 'in_game' ? 'In Game' : (pr.online ? 'Online' : 'Offline')}'),
                          ),
                        );
                      },
                    ),
              // Awards / Relics tab
              ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              RelicBadgeWidget(tier: relicProg.currentHighest, size: 22),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  relicProg.nextTier != null
                                      ? '${relicProg.currentHighest.name} → ${relicProg.nextTier!.name} (${relicProg.winsRemaining} wins left)'
                                      : 'Ascendant Relic Achieved!',
                                  style: const TextStyle(fontWeight: FontWeight.w700),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          LinearProgressIndicator(value: relicProg.progressToNext, color: AscendraColors.gold),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  if (app.titles.isNotEmpty)
                    Wrap(spacing: 8, children: app.titles.map((t) => Chip(label: Text(t))).toList()),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.workspace_premium_outlined),
                    label: const Text('Open Relic Showcase'),
                    onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RelicShowcaseScreen())),
                  ),
                ],
              ),
              // Kingdoms tab
              ListView(
                padding: const EdgeInsets.all(14),
                children: [
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.shield_outlined, color: AscendraColors.gold),
                      title: Text('${app.ownedArmies.length} / 27 Kingdoms Unlocked', style: const TextStyle(fontWeight: FontWeight.w700)),
                      subtitle: Text('Campaign cleared: ${app.clearedCampaignCount(boot.config.bots)} / 27'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const KingdomsScreen())),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProfileAchievement extends StatelessWidget {
  final IconData icon;
  final String label, value;
  const _ProfileAchievement({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return Row(children: [
      Icon(icon, color: s.primary, size: 19),
      const SizedBox(width: 7),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(value, style: const TextStyle(fontSize: 13, height: 1.1, fontWeight: FontWeight.w800)),
        Text(label, style: TextStyle(fontSize: 10.5, height: 1.1, color: s.onSurfaceVariant)),
      ])),
    ]);
  }
}

class _ProfileTabHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double extent;
  final bool twoRows;
  const _ProfileTabHeaderDelegate({required this.extent, required this.twoRows});

  @override
  double get minExtent => extent;
  @override
  double get maxExtent => extent;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final controller = DefaultTabController.of(context);
    final theme = Theme.of(context);
    final s = theme.colorScheme;
    final selectedColor = s.brightness == Brightness.dark
        ? Color.lerp(s.primary, s.onSurface, .35)! : s.primary;
    const tabs = [
      ('Ratings', Icons.leaderboard_outlined),
      ('Games', Icons.history_rounded),
      ('Statistics', Icons.analytics_outlined),
      ('Friends', Icons.people_outline_rounded),
      ('Awards', Icons.workspace_premium_outlined),
      ('Kingdoms', Icons.shield_outlined),
    ];
    return Material(
      color: theme.scaffoldBackgroundColor,
      child: AnimatedBuilder(
        animation: controller,
        builder: (context, _) {
          Widget tab(int i) {
            final active = controller.index == i;
            return Expanded(child: Semantics(
              button: true, selected: active,
              child: InkWell(
                borderRadius: BorderRadius.circular(9),
                onTap: () => controller.animateTo(i),
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active ? s.primary.withValues(alpha: .13) : Colors.transparent,
                    borderRadius: BorderRadius.circular(9),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 1),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(tabs[i].$2, size: 18, color: active ? selectedColor : s.onSurfaceVariant),
                    const SizedBox(height: 3),
                    Text(tabs[i].$1, textAlign: TextAlign.center, maxLines: 1,
                      overflow: TextOverflow.ellipsis, style: TextStyle(
                        fontSize: 10.5, fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                        color: active ? selectedColor : s.onSurfaceVariant,
                      )),
                  ]),
                ),
              ),
            ));
          }
          return Container(
            padding: const EdgeInsets.fromLTRB(6, 3, 6, 5),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: s.outlineVariant))),
            child: twoRows
              ? Column(children: [
                Expanded(child: Row(children: [for (var i = 0; i < 3; i++) tab(i)])),
                const SizedBox(height: 3),
                Expanded(child: Row(children: [for (var i = 3; i < 6; i++) tab(i)])),
              ])
              : Row(children: [for (var i = 0; i < 6; i++) tab(i)]),
          );
        },
      ),
    );
  }

  @override
  bool shouldRebuild(covariant _ProfileTabHeaderDelegate oldDelegate) =>
      oldDelegate.extent != extent || oldDelegate.twoRows != twoRows;
}

/// Complete Cosmetic Customization Studio — preview before equipping, all 12 piece variants per unlocked Army.
class ProfileCustomizationScreen extends ConsumerStatefulWidget {
  const ProfileCustomizationScreen({super.key});

  @override
  ConsumerState<ProfileCustomizationScreen> createState() => _ProfileCustomizationScreenState();
}

class _ProfileCustomizationScreenState extends ConsumerState<ProfileCustomizationScreen> {
  String _selectedAvatarArmyId = 'standard';
  Side _selectedColor = Side.white;
  Role _selectedRole = Role.king;
  String _selectedBoardId = 'standard';
  String _selectedProfileBgId = 'standard';
  String _selectedFrameId = 'frame_standard';
  String _selectedPieceSetId = 'standard';
  String _selectedOpponentPieceSetId = 'standard';
  String _selectedSoundPackId = 'standard';
  String _selectedMoveAnimId = 'anim_move_smooth';
  String _selectedVictoryAnimId = 'anim_victory_standard';

  @override
  void initState() {
    super.initState();
    final c = ref.read(appStateProvider).cosmetics;
    _syncFrom(c);
  }

  void _syncFrom(EquippedCosmetics c) {
    _selectedAvatarArmyId = c.avatarArmyId;
    _selectedColor = c.avatarPieceColor;
    _selectedRole = c.avatarPieceRole;
    _selectedBoardId = c.equippedBoardThemeId;
    _selectedProfileBgId = c.profileBackgroundId;
    _selectedFrameId = c.avatarFrameId;
    _selectedPieceSetId = c.equippedPieceSetId;
    _selectedOpponentPieceSetId = c.opponentPieceSetId;
    _selectedSoundPackId = c.soundPackId;
    _selectedMoveAnimId = c.moveAnimationId;
    _selectedVictoryAnimId = c.victoryAnimationId;
  }

  String _armyLabel(String id, dynamic config) {
    if (id == 'starlight') return 'Starlight (Free)';
    if (id == 'standard') return 'Standard Classic';
    return config.botByArmyId(id)?.armyName ?? id;
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final boardTheme = boot.config.themeFor(_selectedBoardId, highContrast: app.highContrast);
    final bgTheme = boot.config.themeFor(_selectedProfileBgId, highContrast: app.highContrast);
    final baseChoices = ['standard', 'starlight', ...app.ownedArmies.keys];
    final previewableChoices = [
      ...baseChoices,
      ...boot.config.bots.map((b) => b.armyId).where((id) => !baseChoices.contains(id)),
    ];
    final avatarIsEligible = baseChoices.contains(_selectedAvatarArmyId);
    final boardIsEligible = _selectedBoardId == 'standard' || app.ownedArmies.containsKey(_selectedBoardId);
    final bgIsEligible = _selectedProfileBgId == 'standard' || app.ownedArmies.containsKey(_selectedProfileBgId);
    final pieceSetIsEligible = baseChoices.contains(_selectedPieceSetId);
    final oppSetIsEligible = baseChoices.contains(_selectedOpponentPieceSetId);
    final soundIsEligible = baseChoices.contains(_selectedSoundPackId);
    final canSave = avatarIsEligible &&
        boardIsEligible &&
        bgIsEligible &&
        pieceSetIsEligible &&
        oppSetIsEligible &&
        soundIsEligible;
    final avatarPack = boot.config.kingdomsPack?.entryForArmy(_selectedAvatarArmyId);
    String roleCode(Role r) => switch (r) {
          Role.king => 'K',
          Role.queen => 'Q',
          Role.rook => 'R',
          Role.bishop => 'B',
          Role.knight => 'N',
          Role.pawn => 'P',
        };

    final frameColor = _selectedFrameId == 'frame_gold'
        ? AscendraColors.gold
        : _selectedFrameId == 'frame_mint'
            ? AscendraColors.mint
            : bgTheme.accentColor;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Cosmetics Studio'),
        actions: [
          TextButton.icon(
            icon: const Icon(Icons.restore, size: 18),
            label: const Text('Reset Classic'),
            onPressed: () {
              ref.read(appStateProvider.notifier).resetCosmeticsToClassic();
              setState(() => _syncFrom(EquippedCosmetics.classic));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Reset to Standard Classic pieces, board & sounds.')),
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          // Live Preview Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: [bgTheme.primaryColor, bgTheme.secondaryColor]),
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: frameColor, width: 1.5),
            ),
            child: Row(
              children: [
                PlayerAvatarWidget(
                  resolver: boot.resolver,
                  armyId: _selectedAvatarArmyId,
                  pieceColor: _selectedColor,
                  pieceRole: _selectedRole,
                  frameColor: frameColor,
                  size: 62,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        canSave ? 'LIVE PREVIEW' : 'PREVIEW ONLY (LOCKED)',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: canSave ? AscendraColors.gold : AscendraColors.warning,
                        ),
                      ),
                      Text(app.username, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                      Text(
                        '${_armyLabel(_selectedAvatarArmyId, boot.config)} • ${_selectedColor == Side.white ? "White" : "Black"} ${avatarPack?.pieceNameForRoleCode(roleCode(_selectedRole)) ?? _selectedRole.name}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Color(0xFFDDE2EB)),
                      ),
                    ],
                  ),
                ),
                MiniBoardPreview(lightSquare: boardTheme.lightSquare, darkSquare: boardTheme.darkSquare, borderColor: boardTheme.boardBorder, size: 46),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Text('Avatar Piece Source (Preview Any, Equip Eligible)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: previewableChoices.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final id = previewableChoices[idx];
                final eligible = baseChoices.contains(id);
                return ChoiceChip(
                  avatar: eligible ? null : const Icon(Icons.lock_outline, size: 14),
                  label: Text(_armyLabel(id, boot.config)),
                  selected: _selectedAvatarArmyId == id,
                  onSelected: (_) => setState(() => _selectedAvatarArmyId = id),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          const Text('Piece Variant (All 12 Supported, incl. both Pawns)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 4,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 0.92,
            children: [
              for (final c in Side.values)
                for (final r in Role.values)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() {
                      _selectedColor = c;
                      _selectedRole = r;
                    }),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _selectedColor == c && _selectedRole == r
                              ? AscendraColors.gold
                              : Theme.of(context).dividerColor,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          PlayerAvatarWidget(
                            resolver: boot.resolver,
                            armyId: _selectedAvatarArmyId,
                            pieceColor: c,
                            pieceRole: r,
                            frameColor: boardTheme.accentColor,
                            size: 40,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${c == Side.white ? "W" : "B"} ${r.name}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
            ],
          ),
          const SizedBox(height: 16),
          const Text('1. My Chess Pieces (Preview Any, Equip Eligible)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: previewableChoices.map((id) {
              final eligible = baseChoices.contains(id);
              return ChoiceChip(
                avatar: eligible ? null : const Icon(Icons.lock_outline, size: 14),
                label: Text(_armyLabel(id, boot.config)),
                selected: _selectedPieceSetId == id,
                onSelected: (_) => setState(() => _selectedPieceSetId = id),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          const Text('2. Opponent Chess Pieces (Independent Mix & Match)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: previewableChoices.map((id) {
              final eligible = baseChoices.contains(id);
              return ChoiceChip(
                avatar: eligible ? null : const Icon(Icons.lock_outline, size: 14),
                label: Text(_armyLabel(id, boot.config)),
                selected: _selectedOpponentPieceSetId == id,
                onSelected: (_) => setState(() => _selectedOpponentPieceSetId = id),
              );
            }).toList(),
          ),
          const SizedBox(height: 16),
          const Text('3. Chessboard Theme (Preview All, Equip Owned)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 78,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: boot.config.armyThemes.values.map((t) {
                final owned = t.armyId == 'standard' || app.ownedArmies.containsKey(t.armyId);
                return Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: InkWell(
                    onTap: () => setState(() => _selectedBoardId = t.armyId),
                    child: Opacity(
                      opacity: owned ? 1.0 : 0.65,
                      child: Column(
                        children: [
                          MiniBoardPreview(
                            lightSquare: t.lightSquare,
                            darkSquare: t.darkSquare,
                            borderColor: _selectedBoardId == t.armyId ? AscendraColors.gold : t.boardBorder,
                            size: 48,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            t.armyId == 'standard' ? 'Classic' : t.kingName,
                            style: const TextStyle(fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 14),
          const Text('5. Profile Background', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: previewableChoices.where((id) => id != 'starlight').length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, idx) {
                final list = previewableChoices.where((id) => id != 'starlight').toList();
                final id = list[idx];
                final eligible = id == 'standard' || app.ownedArmies.containsKey(id);
                return ChoiceChip(
                  avatar: eligible ? null : const Icon(Icons.lock_outline, size: 14),
                  label: Text(_armyLabel(id, boot.config)),
                  selected: _selectedProfileBgId == id,
                  onSelected: (_) => setState(() => _selectedProfileBgId = id),
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          const Text('6. Avatar Frame', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {'frame_standard': 'Classic', 'frame_mint': 'Mint', 'frame_gold': 'Royal Gold'}.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _selectedFrameId == entry.key,
                  onSelected: (_) => setState(() => _selectedFrameId = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('7. Gameplay Sound Pack (Independent)', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: previewableChoices.map((id) {
              final eligible = baseChoices.contains(id);
              return ChoiceChip(
                avatar: eligible ? null : const Icon(Icons.lock_outline, size: 14),
                label: Text(_armyLabel(id, boot.config)),
                selected: _selectedSoundPackId == id,
                onSelected: (_) => setState(() => _selectedSoundPackId = id),
              );
            }).toList(),
          ),
          const SizedBox(height: 14),
          const Text('8. Move Animation', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                'anim_move_smooth': 'Smooth (240ms)',
                'anim_move_fast': 'Fast (120ms)',
                'anim_move_instant': 'Instant',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _selectedMoveAnimId == entry.key,
                  onSelected: (_) => setState(() => _selectedMoveAnimId = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 14),
          const Text('9. Victory Animation', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in {
                'anim_victory_standard': 'Standard',
                'anim_victory_subtle': 'Subtle',
                'anim_victory_royal': 'Royal Burst',
              }.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _selectedVictoryAnimId == entry.key,
                  onSelected: (_) => setState(() => _selectedVictoryAnimId = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 18),
          ElevatedButton(
            onPressed: canSave
                ? () {
                    final err = ref.read(appStateProvider.notifier).updateCosmetics(
                          app.cosmetics.copyWith(
                            avatarArmyId: _selectedAvatarArmyId,
                            avatarPieceColor: _selectedColor,
                            avatarPieceRole: _selectedRole,
                            equippedPieceSetId: _selectedPieceSetId,
                            opponentPieceSetId: _selectedOpponentPieceSetId,
                            soundPackId: _selectedSoundPackId,
                            equippedBoardThemeId: _selectedBoardId,
                            profileBackgroundId: _selectedProfileBgId,
                            avatarFrameId: _selectedFrameId,
                            moveAnimationId: _selectedMoveAnimId,
                            victoryAnimationId: _selectedVictoryAnimId,
                          ),
                        );
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(err ?? 'Cosmetics saved!')),
                    );
                    if (err == null) Navigator.pop(context);
                  }
                : null,
            child: Text(canSave ? 'Save Equipped Cosmetics' : 'Unlock Selected Army to Equip'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const Icon(Icons.restore),
            label: const Text('Reset to Classic'),
            onPressed: () {
              ref.read(appStateProvider.notifier).resetCosmeticsToClassic();
              setState(() => _syncFrom(EquippedCosmetics.classic));
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('All cosmetics reset to Standard Classic.')),
              );
            },
          ),
        ],
      ),
    );
  }
}

class RelicShowcaseScreen extends ConsumerWidget {
  const RelicShowcaseScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appStateProvider);
    final boot = ref.watch(bootstrapProvider);
    final tiers = boot.config.relicTiers;
    final prog = app.relicProgress(tiers);

    return Scaffold(
      appBar: AppBar(title: const Text('Player Relics')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Theme.of(context).cardTheme.color,
              borderRadius: BorderRadius.circular(AscendraRadii.lg),
              border: Border.all(color: AscendraColors.goldMuted),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Verified Ranked Wins: ${prog.verifiedWins}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                const SizedBox(height: 4),
                Text(
                  'Relics are permanent cosmetic badges earned strictly from cumulative verified Ranked Online Wins (zero win-rate % rule, zero gameplay advantage, fraudulent wins excluded).',
                  style: TextStyle(fontSize: 11.5, color: Colors.grey.shade400),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ...tiers.map((tier) {
            final earned = app.counters.verifiedRankedWins >= tier.requiredVerifiedWins;
            final gifted = app.ownerRelicIds.contains(tier.id);
            final unlocked = earned || gifted;
            final equipped = app.cosmetics.equippedRelicId == tier.id;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                child: ListTile(
                  leading: RelicBadgeWidget(tier: tier, size: 28),
                  title: Text(tier.name, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(gifted && !earned ? 'Owner cosmetic access · not earned' : '${tier.requiredVerifiedWins}+ verified ranked wins'),
                  trailing: unlocked
                      ? (equipped
                          ? const Text('Equipped', style: TextStyle(color: AscendraColors.success, fontWeight: FontWeight.w700, fontSize: 12))
                          : TextButton(
                              onPressed: () => ref
                                  .read(appStateProvider.notifier)
                                  .updateCosmetics(app.cosmetics.copyWith(equippedRelicId: tier.id)),
                              child: const Text('Equip'),
                            ))
                      : const Icon(Icons.lock_outline, size: 18, color: Colors.grey),
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late TextEditingController _urlCtrl;

  @override
  void initState() {
    super.initState();
    _urlCtrl = TextEditingController(text: ref.read(appStateProvider).backendUrl);
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);

    return Scaffold(
      appBar: AppBar(title: const Text('Settings & Accessibility')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.color_lens_outlined, color: AscendraColors.gold),
              title: const Text('Interface Theme (6 Themes)', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text('${app.appThemeId.displayName} · Live preview, Apply / Cancel / Reset'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const ThemePickerScreen()),
              ),
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            title: const Text('Dark Theme (Quick Toggle)'),
            value: app.darkMode,
            onChanged: (v) => notifier.setDarkMode(v),
          ),
          SwitchListTile(
            title: const Text('High-Contrast Accessibility Mode'),
            value: app.highContrast,
            onChanged: (v) => notifier.setHighContrast(v),
          ),
          SwitchListTile(
            title: const Text('Reduced Motion'),
            value: app.reducedMotion,
            onChanged: (v) => notifier.setReducedMotion(v),
          ),
          SwitchListTile(
            title: const Text('Show Board Coordinates'),
            value: app.showCoordinates,
            onChanged: (v) => notifier.setShowCoordinates(v),
          ),
          SwitchListTile(
            title: const Text('Legal Move Highlights'),
            value: app.showLegalHighlights,
            onChanged: (v) => notifier.setShowLegalHighlights(v),
          ),
          SwitchListTile(
            title: const Text('Auto-Rotate Board in Pass & Play'),
            value: app.autoRotatePassAndPlay,
            onChanged: (v) => notifier.setAutoRotatePassAndPlay(v),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Animation Speed: ${app.animationSpeed.toStringAsFixed(1)}x', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 0.5,
                  max: 2.0,
                  divisions: 3,
                  value: app.animationSpeed,
                  onChanged: (v) => notifier.setAnimationSpeed(v),
                ),
                Text('Master Volume: ${(app.audioSettings.masterVolume * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 0,
                  max: 1,
                  value: app.audioSettings.masterVolume,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(masterVolume: v)),
                ),
                Text('Music Volume: ${(app.audioSettings.musicVolume * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 0,
                  max: 1,
                  value: app.audioSettings.musicVolume,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(musicVolume: v)),
                ),
                Text('SFX Volume: ${(app.audioSettings.sfxVolume * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 0,
                  max: 1,
                  value: app.audioSettings.sfxVolume,
                  onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(sfxVolume: v)),
                ),
              ],
            ),
          ),
          SwitchListTile(
            title: const Text('Gameplay Sounds'),
            value: app.audioSettings.gameplaySoundsEnabled,
            onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(gameplaySoundsEnabled: v)),
          ),
          SwitchListTile(
            title: const Text('Notification Sounds'),
            value: app.audioSettings.notificationSoundsEnabled,
            onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(notificationSoundsEnabled: v)),
          ),
          SwitchListTile(
            title: const Text('Haptic Feedback (Vibration)'),
            value: app.audioSettings.hapticsEnabled,
            onChanged: (v) => notifier.updateAudioSettings(app.audioSettings.copyWith(hapticsEnabled: v)),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Connection & performance',
                  style: AscendraTheme.serifStyle(context, fontSize: 18),
                ),
                const SizedBox(height: 4),
                Text(
                  app.backendOnline ? 'Connected' : 'Offline',
                  style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
                const SizedBox(height: 10),
                Text('Practice engine strength: ${app.aiDepthCap}', style: const TextStyle(fontWeight: FontWeight.w600)),
                Slider(
                  min: 1,
                  max: 3,
                  divisions: 2,
                  value: app.aiDepthCap.toDouble(),
                  label: '${app.aiDepthCap}',
                  onChanged: (v) => notifier.setAiDepthCap(v.round()),
                ),
                const SizedBox(height: 10),
                FormFieldCaption(label: 'Backend Server URL (HTTPS)', child: TextField(
                  controller: _urlCtrl,
                  decoration: const InputDecoration(
                    hintText: 'https://chess-ascendra.onrender.com',
                  ),
                )),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      label: const Text('Production (Render HTTPS)'),
                      onPressed: () => setState(() => _urlCtrl.text = 'https://chess-ascendra.onrender.com'),
                    ),
                    if (!kReleaseMode) ...[
                      ActionChip(
                        label: const Text('USB Dev (127.0.0.1:3000)'),
                        onPressed: () => setState(() => _urlCtrl.text = 'http://127.0.0.1:3000'),
                      ),
                      ActionChip(
                        label: const Text('Emulator Dev (10.0.2.2:3000)'),
                        onPressed: () => setState(() => _urlCtrl.text = 'http://10.0.2.2:3000'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                ElevatedButton(
                  onPressed: () async {
                    await notifier.setBackendUrl(_urlCtrl.text);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(ref.read(appStateProvider).backendStatusLabel)),
                      );
                    }
                  },
                  child: const Text('Save & Test Backend Connection'),
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.mic_outlined, color: AscendraColors.mint),
                  title: const Text('Voice & Blindfold Chess', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text('Mode: ${app.voicePreferences.mode.name} • ${app.voicePreferences.language}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const VoiceChessSettingsScreen()),
                  ),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.backup_outlined, color: AscendraColors.gold),
                  title: const Text('Export Local Backup (JSON)', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Copy local campaign, kingdoms, settings & PGNs before migrating APK'),
                  trailing: const Icon(Icons.copy, size: 18),
                  onTap: () {
                    final jsonStr = const JsonEncoder.withIndent('  ').convert(notifier.exportLocalBackupJson());
                    Clipboard.setData(ClipboardData(text: jsonStr));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Local backup snapshot copied to clipboard.')),
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.system_update_rounded, color: AscendraColors.mint),
                  title: const Text('Check for App Updates', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Download verified release APK from GitHub Releases'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    final updater = AppUpdateService();
                    final res = await updater.checkForUpdates();
                    if (!context.mounted) return;
                    if (res == null) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Could not reach update server right now.')),
                      );
                    } else if (!res.hasUpdate) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text('You are up to date (v${res.installed.versionName}).')),
                      );
                    } else {
                      await showUpdateDialog(context, update: res, service: updater);
                    }
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.palette_outlined, color: AscendraColors.gold),
                  title: const Text('Cosmetics Studio (Classic & Fantasy)', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Independent My Pieces, Opponent Pieces, Board & Sounds everywhere'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ProfileCustomizationScreen()),
                  ),
                ),
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.policy_outlined, color: AscendraColors.sage),
                  title: const Text('Legal & Privacy Policies', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Terms v1.0, Privacy, Fair Play, AI Policy, Licenses & Delete Account'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const LegalDocumentsScreen()),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  bool _isRegister = false;
  Map<String, dynamic>? _placement;
  String? _countryChoice;
  final _userCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  String? _error;
  String? _usernameError;
  String? _usernameStatus;
  bool _checkingUsername = false;
  bool _loading = false;
  bool _acceptedLegal = false; // Strictly unchecked by default!
  Timer? _usernameDebounce;

  @override
  void dispose() {
    _usernameDebounce?.cancel();
    _userCtrl.dispose();
    _emailCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  void _onUsernameChanged(String raw) {
    final check = UsernameValidator.validate(raw);
    _usernameDebounce?.cancel();
    setState(() {
      _usernameError = check.valid ? null : check.error;
      _usernameStatus = null;
      _checkingUsername = check.valid;
    });
    if (!check.valid) return;
    _usernameDebounce = Timer(const Duration(milliseconds: 450), () async {
      final res = await ref.read(appStateProvider.notifier).checkUsernameAvailability(raw);
      if (!mounted || _userCtrl.text.trim() != raw.trim()) return;
      setState(() {
        _checkingUsername = false;
        if (!res.valid || !res.available) {
          _usernameError = res.error ?? 'Username unavailable.';
          _usernameStatus = null;
        } else {
          _usernameError = null;
          _usernameStatus = 'Username is available!';
        }
      });
    });
  }

  Future<void> _showForgotPasswordSheet() async {
    final emailCtrl = TextEditingController(text: _emailCtrl.text.trim());
    final tokenCtrl = TextEditingController();
    final newPassCtrl = TextEditingController();
    String? info;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.of(ctx).viewInsets.bottom + 18),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text('Password Recovery', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text(
                    'Request a single-use recovery token by email, then enter that token and your new password below. The server will tell you if email delivery is unavailable.',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade400),
                  ),
                  const SizedBox(height: 12),
                  FormFieldCaption(label: 'Account Email', child: TextField(controller: emailCtrl, decoration: const InputDecoration(isDense: true))),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: () async {
                      final msg = await ref.read(appStateProvider.notifier).requestPasswordReset(emailCtrl.text);
                      if (ctx.mounted) setSheetState(() => info = msg);
                    },
                    child: const Text('Request Recovery Token'),
                  ),
                  const Divider(height: 22),
                  FormFieldCaption(label: 'One-Time Reset Token (if issued)', child: TextField(controller: tokenCtrl, decoration: const InputDecoration(isDense: true))),
                  const SizedBox(height: 8),
                  FormFieldCaption(label: 'New Password (min 8 chars)', child: TextField(controller: newPassCtrl, obscureText: true, decoration: const InputDecoration(isDense: true))),
                  const SizedBox(height: 8),
                  ElevatedButton(
                    onPressed: () async {
                      final err = await ref.read(appStateProvider.notifier).resetPasswordWithToken(tokenCtrl.text, newPassCtrl.text);
                      if (ctx.mounted) setSheetState(() => info = err ?? 'Password updated! Previous sessions invalidated.');
                    },
                    child: const Text('Reset Password'),
                  ),
                  if (info != null) ...[
                    const SizedBox(height: 10),
                    Text(info!, style: const TextStyle(fontSize: 12, color: AscendraColors.gold)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
    emailCtrl.dispose();
    tokenCtrl.dispose();
    newPassCtrl.dispose();
  }

  Future<void> _showChangePasswordDialog() async {
    final curCtrl = TextEditingController();
    final nextCtrl = TextEditingController();
    String? msg;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          title: const Text('Change Password'),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              FormFieldCaption(label: 'Current Password', child: TextField(controller: curCtrl, obscureText: true, decoration: const InputDecoration())),
              const SizedBox(height: 8),
              FormFieldCaption(label: 'New Password (min 8 chars)', child: TextField(controller: nextCtrl, obscureText: true, decoration: const InputDecoration())),
              if (msg != null) ...[
                const SizedBox(height: 8),
                Text(msg!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12)),
              ],
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final err = await ref.read(appStateProvider.notifier).changePassword(
                      currentPassword: curCtrl.text,
                      newPassword: nextCtrl.text,
                    );
                if (err == null && ctx.mounted) {
                  Navigator.pop(ctx);
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Password changed. Other sessions invalidated.')),
                    );
                  }
                } else {
                  if (ctx.mounted) setDlgState(() => msg = err);
                }
              },
              child: const Text('Update'),
            ),
          ],
        ),
      ),
    );
    curCtrl.dispose();
    nextCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = ref.watch(appStateProvider);
    final notifier = ref.read(appStateProvider.notifier);
    final upgradingGuest = app.isGuest && notifier.apiClient.authenticatedUserId != null;
    final previousCountry = CountryInfo.byCode(app.countryCode);
    final suggested = CountryInfo.suggestFromRegion(PlatformDispatcher.instance.locale.countryCode);
    final country = CountryInfo.byCode(_countryChoice ?? (upgradingGuest || previousCountry.code != 'UN' ? previousCountry.code : suggested?.code));
    return Scaffold(
      appBar: AppBar(title: Text(_isRegister ? 'Create Account' : 'Sign In')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Center(child: AscendraLogoMark(size: 64)),
          const SizedBox(height: 10),
          const Center(child: Text('Chess Ascendra', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
          const Center(child: Text('Defeat. Unlock. Ascend.', style: TextStyle(color: AscendraColors.gold, fontSize: 12.5))),
          const SizedBox(height: 20),
          if (!app.isGuest && app.sessionActive) ...[
            Card(
              child: ListTile(
                leading: const Icon(Icons.verified_user_outlined, color: AscendraColors.mint),
                title: Text('Signed in as ${app.username}'),
                subtitle: Text(app.playerCode),
                trailing: TextButton(
                  onPressed: () async {
                    await notifier.logout();
                    if (context.mounted) Navigator.pop(context);
                  },
                  child: const Text('Sign Out'),
                ),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              icon: const Icon(Icons.lock_reset),
              label: const Text('Change Password'),
              onPressed: _showChangePasswordDialog,
            ),
            const Divider(height: 28),
          ],
          if (_isRegister) ...[
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Username rules: ${UsernameValidator.minLength}–${UsernameValidator.maxLength} characters • '
                '${UsernameValidator.allowedCharactersLabel} • No spaces • Case-insensitive unique '
                '(independent of AI opponent names).',
                style: TextStyle(fontSize: 11.5),
              ),
            ),
            FormFieldCaption(label: 'Username', child: TextField(
              controller: _userCtrl,
              onChanged: _onUsernameChanged,
              decoration: InputDecoration(
                errorText: _usernameError,
                helperText: _checkingUsername ? 'Checking availability...' : _usernameStatus,
                helperStyle: const TextStyle(color: AscendraColors.success),
              ),
            )),
            const SizedBox(height: 10),
          ],
          FormFieldCaption(label: 'Email', child: TextField(controller: _emailCtrl, keyboardType: TextInputType.emailAddress, decoration: const InputDecoration())),
          const SizedBox(height: 10),
          FormFieldCaption(label: 'Password (min 8 chars)', child: TextField(controller: _passCtrl, obscureText: true, decoration: const InputDecoration())),
          if (_isRegister) ...[
            const SizedBox(height: 14),
            SkillPlacement(value: _placement, onChanged: (v) => setState(() => _placement = v)),
          ],
          if (!_isRegister)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: _showForgotPasswordSheet,
                child: const Text('Forgot Password?', style: TextStyle(fontSize: 12)),
              ),
            ),
          if (_isRegister) ...[
            const SizedBox(height: 10),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CountryFlagWidget(countryCode: country.code, countryName: country.name, width: 28, height: 20),
              title: const Text('Country / Region (optional)'),
              subtitle: Text('${country.name} • edit or hide your flag later'),
              trailing: const Icon(Icons.chevron_right),
              onTap: _loading ? null : () async {
                final picked = await showCountryPickerSheet(context, selectedCode: country.code);
                if (picked != null && mounted) setState(() => _countryChoice = picked.code);
              },
            ),
            const Text('Suggested from device region when available. Choose International / Unspecified if you prefer.', style: TextStyle(fontSize: 11.5)),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Checkbox(
                    value: _acceptedLegal,
                    onChanged: (v) => setState(() => _acceptedLegal = v ?? false),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10, right: 6, bottom: 6),
                      child: Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text('I agree to the ', style: TextStyle(fontSize: 12)),
                          GestureDetector(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const LegalDocumentsScreen(initialDocType: 'terms_of_service')),
                            ),
                            child: const Text('Terms of Service', style: TextStyle(fontSize: 12, color: AscendraColors.sage, fontWeight: FontWeight.w700)),
                          ),
                          const Text(' and acknowledge the ', style: TextStyle(fontSize: 12)),
                          GestureDetector(
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => const LegalDocumentsScreen(initialDocType: 'privacy_policy')),
                            ),
                            child: const Text('Privacy Policy', style: TextStyle(fontSize: 12, color: AscendraColors.sage, fontWeight: FontWeight.w700)),
                          ),
                          const Text(' (draft v1.0; mic & ads stay separate).', style: TextStyle(fontSize: 11.5, color: AscendraColors.slate)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: const TextStyle(color: AscendraColors.danger, fontSize: 12.5)),
          ],
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: (_loading || (_isRegister && !_acceptedLegal))
                ? null
                : () async {
                    if (_isRegister) {
                      final check = UsernameValidator.validate(_userCtrl.text);
                      if (!check.valid || _usernameError != null) {
                        setState(() => _error = check.error ?? _usernameError ?? 'Please choose a valid username.');
                        return;
                      }
                    }
                    if (_isRegister && (_placement == null ||
                        (['advanced', 'master'].contains(_placement!['level']) && (_placement!['answers'] as List? ?? []).length != 3))) {
                      setState(() => _error = 'Choose a level and complete any required puzzles.');
                      return;
                    }
                    if (_passCtrl.text.length < (_isRegister ? 8 : 1)) {
                      setState(() => _error = 'Password must be at least 8 characters.');
                      return;
                    }
                    setState(() {
                      _loading = true;
                      _error = null;
                    });
                    final err = _isRegister
                        ? await notifier.registerWithBackend(_userCtrl.text, _emailCtrl.text, _passCtrl.text, countryCode: upgradingGuest && _countryChoice == null ? null : country.code, placement: _placement)
                        : await notifier.loginWithBackend(_emailCtrl.text, _passCtrl.text);
                    if (!mounted) return;
                    setState(() {
                      _loading = false;
                      _error = err;
                    });
                    if (err == null && context.mounted) {
                      Navigator.pop(context);
                    }
                  },
            child: Text(_loading ? 'Connecting...' : (_isRegister ? 'Register' : 'Sign In')),
          ),
          TextButton(
            onPressed: () => setState(() {
              _isRegister = !_isRegister;
              _error = null;
            }),
            child: Text(_isRegister ? 'Already have an account? Sign In' : 'New player? Create Account'),
          ),
          const Divider(height: 28),
          OutlinedButton(
            onPressed: _loading ? null : () async {
              await notifier.continueAsLocalGuest();
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('Continue Offline as Guest'),
          ),
        ],
      ),
    );
  }
}
