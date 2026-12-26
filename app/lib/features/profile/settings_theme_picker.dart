import 'dart:math' as math;

import 'package:dartchess/dartchess.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';
import '../../domain/services/asset_resolver.dart';
import '../../shared/widgets/piece_asset_widget.dart';
import 'profile_and_settings_screens.dart';

/// Theme customization screen with large live chessboard preview and tabs:
/// `Board`, `Pieces`, `Background`, `Sounds`, and `App Theme` (6 cross-platform palettes).
class ThemePickerScreen extends ConsumerStatefulWidget {
  const ThemePickerScreen({super.key});

  @override
  ConsumerState<ThemePickerScreen> createState() => _ThemePickerScreenState();
}

class _ThemePickerScreenState extends ConsumerState<ThemePickerScreen> {
  late AscendraThemeId _draftAppTheme;
  late AscendraThemeId _originalAppTheme;
  late String _draftBoardId;
  late String _draftPieceId;
  late String _draftBgId;
  late String _draftSoundId;

  @override
  void initState() {
    super.initState();
    final app = ref.read(appStateProvider);
    _originalAppTheme = app.appThemeId;
    _draftAppTheme = app.appThemeId;
    _draftBoardId = app.cosmetics.equippedBoardThemeId;
    _draftPieceId = app.cosmetics.equippedPieceSetId;
    _draftBgId = app.cosmetics.profileBackgroundId;
    _draftSoundId = app.cosmetics.soundPackId;
  }

  Widget _miniBoard(
    PieceAssetResolver resolver,
    Color light,
    Color dark,
    String pieceSetId,
  ) {
    return AspectRatio(
      aspectRatio: 1,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: GridView.builder(
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 4,
          ),
          itemCount: 16,
          itemBuilder: (_, idx) {
            final r = idx ~/ 4;
            final c = idx % 4;
            final isLight = (r + c).isEven;
            final role = switch (idx) {
              0 || 12 => Role.rook,
              1 || 13 => Role.knight,
              2 || 14 => Role.bishop,
              3 => Role.queen,
              15 => Role.king,
              _ => null,
            };
            return ColoredBox(
              color: isLight ? light : dark,
              child: role == null
                  ? const SizedBox.expand()
                  : LayoutBuilder(
                      builder: (context, limits) => Center(
                        child: PieceAssetWidget(
                          key: ValueKey('theme-board-piece-$idx'),
                          resolver: resolver,
                          armyId: pieceSetId,
                          color: r == 0 ? Side.black : Side.white,
                          role: role,
                          size:
                              math.min(limits.maxWidth, limits.maxHeight) * .9,
                        ),
                      ),
                    ),
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final boot = ref.watch(bootstrapProvider);
    final app = ref.watch(appStateProvider);
    final previewPalette = AscendraThemePalette.byId(_draftAppTheme);
    final boardTheme = boot.config.themeFor(
      _draftBoardId,
      highContrast: app.highContrast,
    );
    final changed =
        _draftAppTheme != _originalAppTheme ||
        _draftBoardId != app.cosmetics.equippedBoardThemeId ||
        _draftPieceId != app.cosmetics.equippedPieceSetId ||
        _draftBgId != app.cosmetics.profileBackgroundId ||
        _draftSoundId != app.cosmetics.soundPackId;

    final eligibleArmies = <String>{
      'standard',
      'starlight',
      ...app.ownedArmies.keys,
    };
    final allThemes = boot.config.armyThemes.values.toList();
    final allArmies = [
      (id: 'standard', name: 'Standard'),
      (id: 'starlight', name: 'Starlight'),
      ...boot.config.bots.map((b) => (id: b.armyId, name: b.armyName)),
    ];

    return DefaultTabController(
      length: 5,
      child: Scaffold(
        backgroundColor: previewPalette.bg,
        appBar: AppBar(
          backgroundColor: previewPalette.nav,
          foregroundColor: previewPalette.textPrimary,
          title: const Text('Theme'),
          actions: [
            IconButton(
              tooltip: 'Full Cosmetics Studio',
              icon: const Icon(Icons.tune_rounded),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const ProfileCustomizationScreen(),
                ),
              ),
            ),
          ],
          bottom: TabBar(
            isScrollable: true,
            labelColor: previewPalette.accent,
            unselectedLabelColor: previewPalette.textSecondary,
            indicatorColor: previewPalette.primary,
            tabs: const [
              Tab(text: 'Board'),
              Tab(text: 'Pieces'),
              Tab(text: 'Background'),
              Tab(text: 'Sounds'),
              Tab(text: 'App Theme'),
            ],
          ),
        ),
        body: SafeArea(
          child: Column(
            children: [
              // Large live board preview
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 8),
                child: SizedBox(
                  height: 196,
                  child: Center(
                    child: _miniBoard(
                      boot.resolver,
                      boardTheme.lightSquare,
                      boardTheme.darkSquare,
                      _draftPieceId,
                    ),
                  ),
                ),
              ),
              Expanded(
                child: TabBarView(
                  children: [
                    // Board
                    GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 0.92,
                          ),
                      itemCount: allThemes.length,
                      itemBuilder: (_, i) {
                        final t = allThemes[i];
                        final unlocked =
                            t.armyId == 'standard' ||
                            t.armyId == 'starlight' ||
                            eligibleArmies.contains(t.armyId);
                        final selected = _draftBoardId == t.armyId;
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (!unlocked) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unlock ${t.armyName} in Kingdoms to equip.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setState(() => _draftBoardId = t.armyId);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: previewPalette.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected
                                    ? previewPalette.primary
                                    : previewPalette.border,
                                width: selected ? 2.2 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Container(color: t.lightSquare),
                                      ),
                                      Expanded(
                                        child: Container(color: t.darkSquare),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        t.armyName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: previewPalette.textPrimary,
                                        ),
                                      ),
                                    ),
                                    if (!unlocked)
                                      Icon(
                                        Icons.lock_outline,
                                        size: 12,
                                        color: previewPalette.textSecondary,
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    // Pieces
                    GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: .91,
                          ),
                      itemCount: allArmies.length,
                      itemBuilder: (_, i) {
                        final a = allArmies[i];
                        final unlocked = eligibleArmies.contains(a.id);
                        final selected = _draftPieceId == a.id;
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (!unlocked) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unlock ${a.name} in Kingdoms to equip.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setState(() => _draftPieceId = a.id);
                          },
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: previewPalette.surface,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected
                                    ? previewPalette.primary
                                    : previewPalette.border,
                                width: selected ? 2.2 : 1,
                              ),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (context, limits) {
                                      final size = math.min(
                                        limits.maxWidth,
                                        limits.maxHeight,
                                      );
                                      return Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          Semantics(
                                            label: '${a.name} king preview',
                                            image: true,
                                            child: PieceAssetWidget(
                                              key: ValueKey(
                                                'theme-piece-preview-${a.id}',
                                              ),
                                              resolver: boot.resolver,
                                              armyId: a.id,
                                              color: Side.white,
                                              role: Role.king,
                                              size: size * .95,
                                            ),
                                          ),
                                          if (!unlocked || selected)
                                            Positioned(
                                              top: 0,
                                              right: 0,
                                              child: Icon(
                                                unlocked
                                                    ? Icons.check_circle
                                                    : Icons.lock_outline,
                                                size: 14,
                                                color: selected
                                                    ? previewPalette.primary
                                                    : previewPalette
                                                          .textSecondary,
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  a.name,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: previewPalette.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    // Background
                    GridView.builder(
                      padding: const EdgeInsets.all(14),
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            mainAxisSpacing: 8,
                            crossAxisSpacing: 8,
                            childAspectRatio: 1.8,
                          ),
                      itemCount: allThemes.length,
                      itemBuilder: (_, i) {
                        final t = allThemes[i];
                        final unlocked =
                            t.armyId == 'standard' ||
                            t.armyId == 'starlight' ||
                            eligibleArmies.contains(t.armyId);
                        final selected = _draftBgId == t.armyId;
                        return InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () {
                            if (!unlocked) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unlock ${t.armyName} in Kingdoms to equip.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setState(() => _draftBgId = t.armyId);
                          },
                          child: Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                colors: [t.primaryColor, t.secondaryColor],
                              ),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: selected
                                    ? previewPalette.primary
                                    : previewPalette.border,
                                width: selected ? 2.4 : 1,
                              ),
                            ),
                            padding: const EdgeInsets.all(10),
                            alignment: Alignment.bottomLeft,
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    t.armyName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w700,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                                if (!unlocked)
                                  const Icon(
                                    Icons.lock_outline,
                                    size: 13,
                                    color: Colors.white70,
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    // Sounds
                    ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: allArmies.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 6),
                      itemBuilder: (_, i) {
                        final a = allArmies[i];
                        final unlocked = eligibleArmies.contains(a.id);
                        final selected = _draftSoundId == a.id;
                        return ListTile(
                          tileColor: previewPalette.surface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: selected
                                  ? previewPalette.primary
                                  : previewPalette.border,
                              width: selected ? 2 : 1,
                            ),
                          ),
                          leading: Icon(
                            unlocked
                                ? Icons.volume_up_outlined
                                : Icons.lock_outline,
                            color: selected
                                ? previewPalette.primary
                                : previewPalette.textSecondary,
                          ),
                          title: Text(
                            a.name,
                            style: TextStyle(
                              color: previewPalette.textPrimary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          trailing: selected
                              ? Icon(
                                  Icons.check_circle,
                                  color: previewPalette.primary,
                                )
                              : null,
                          onTap: () {
                            if (!unlocked) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Unlock ${a.name} in Kingdoms to use its sounds.',
                                  ),
                                ),
                              );
                              return;
                            }
                            setState(() => _draftSoundId = a.id);
                          },
                        );
                      },
                    ),
                    // App Theme (6 cross-platform palettes)
                    ListView(
                      padding: const EdgeInsets.all(14),
                      children: [
                        for (final p in AscendraThemePalette.all)
                          InkWell(
                            borderRadius: BorderRadius.circular(11),
                            onTap: () => setState(() => _draftAppTheme = p.id),
                            child: Container(
                              padding: const EdgeInsets.all(12),
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(
                                color: previewPalette.surface,
                                borderRadius: BorderRadius.circular(11),
                                border: Border.all(
                                  color: _draftAppTheme == p.id
                                      ? previewPalette.primary
                                      : previewPalette.border,
                                  width: _draftAppTheme == p.id ? 2 : 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  for (final c in [
                                    p.nav,
                                    p.bg,
                                    p.surface,
                                    p.primary,
                                    p.gold,
                                  ])
                                    Container(width: 14, height: 26, color: c),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          p.id.displayName,
                                          style: TextStyle(
                                            fontWeight: FontWeight.w800,
                                            color: previewPalette.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          p.id.description,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: previewPalette.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (_draftAppTheme == p.id)
                                    Icon(
                                      Icons.check_circle,
                                      color: previewPalette.primary,
                                      size: 20,
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                decoration: BoxDecoration(
                  color: previewPalette.nav,
                  border: Border(top: BorderSide(color: previewPalette.border)),
                ),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: Text(
                        'Cancel',
                        style: TextStyle(color: previewPalette.textSecondary),
                      ),
                    ),
                    TextButton(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                      ),
                      onPressed: () => setState(() {
                        _draftAppTheme = AscendraThemeId.midnightBlue;
                        _draftBoardId = 'standard';
                        _draftPieceId = 'standard';
                        _draftBgId = 'standard';
                        _draftSoundId = 'standard';
                      }),
                      child: Text(
                        'Reset',
                        style: TextStyle(color: previewPalette.gold),
                      ),
                    ),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size(48, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        backgroundColor: previewPalette.primary,
                        foregroundColor: previewPalette.onPrimary,
                      ),
                      onPressed: () async {
                        final notifier = ref.read(appStateProvider.notifier);
                        await notifier.setAppThemeId(_draftAppTheme);
                        final err = notifier.updateCosmetics(
                          app.cosmetics.copyWith(
                            equippedBoardThemeId: _draftBoardId,
                            equippedPieceSetId: _draftPieceId,
                            profileBackgroundId: _draftBgId,
                            soundPackId: _draftSoundId,
                          ),
                        );
                        if (err != null && context.mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(err)));
                          return;
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Theme saved (${_draftAppTheme.displayName}).',
                              ),
                            ),
                          );
                          Navigator.pop(context);
                        }
                      },
                      child: Text(changed ? 'Apply Theme' : 'Done'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
