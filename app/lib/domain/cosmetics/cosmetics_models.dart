import 'dart:convert';
import 'package:dartchess/dartchess.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import '../../core/theme/design_tokens.dart';

/// Complete versioned theme manifest for each of the 27 official Armies.
/// Replaces placeholders seamlessly once custom artwork & sound packs arrive.
class ArmyThemeManifest {
  final String armyId;
  final String kingName;
  final String armyName;
  final int targetElo;
  final String kingPortrait;
  final String kingThumbnail;
  final String challengeBackground;
  final String profileBackground;
  final String boardBackground;
  final String whitePieceAssets;
  final String blackPieceAssets;
  final String profileAvatarAssets;
  final String avatarFrame;
  final Color primaryColor;
  final Color secondaryColor;
  final Color accentColor;
  final Color lightSquare;
  final Color darkSquare;
  final Color boardBorder;
  final Color selectedSquare;
  final Color lastMoveHighlight;
  final Color checkHighlight;
  final String moveSound;
  final String captureSound;
  final String checkSound;
  final String promotionSound;
  final String victorySound;
  final String defeatSound;
  final String victoryAnimation;
  final String promotionAnimation;
  final String unlockAnimation;

  const ArmyThemeManifest({
    required this.armyId,
    required this.kingName,
    required this.armyName,
    required this.targetElo,
    required this.kingPortrait,
    required this.kingThumbnail,
    required this.challengeBackground,
    required this.profileBackground,
    required this.boardBackground,
    required this.whitePieceAssets,
    required this.blackPieceAssets,
    required this.profileAvatarAssets,
    required this.avatarFrame,
    required this.primaryColor,
    required this.secondaryColor,
    required this.accentColor,
    required this.lightSquare,
    required this.darkSquare,
    required this.boardBorder,
    required this.selectedSquare,
    required this.lastMoveHighlight,
    required this.checkHighlight,
    required this.moveSound,
    required this.captureSound,
    required this.checkSound,
    required this.promotionSound,
    required this.victorySound,
    required this.defeatSound,
    required this.victoryAnimation,
    required this.promotionAnimation,
    required this.unlockAnimation,
  });

  static const standard = ArmyThemeManifest(
    armyId: 'standard',
    kingName: 'Classic',
    armyName: 'Standard Classic',
    targetElo: 0,
    kingPortrait: '',
    kingThumbnail: '',
    challengeBackground: '',
    profileBackground: '',
    boardBackground: '',
    whitePieceAssets: 'assets/chess/standard/white',
    blackPieceAssets: 'assets/chess/standard/black',
    profileAvatarAssets: 'assets/chess/standard',
    avatarFrame: 'frame_standard',
    primaryColor: Color(0xFF28303D),
    secondaryColor: Color(0xFF141821),
    accentColor: AscendraColors.gold,
    lightSquare: AscendraColors.boardLightDefault,
    darkSquare: AscendraColors.boardDarkDefault,
    boardBorder: Color(0xFF3E4A40),
    selectedSquare: AscendraColors.boardLightHighlight,
    lastMoveHighlight: AscendraColors.boardLightHighlight,
    checkHighlight: AscendraColors.checkRed,
    moveSound: 'assets/audio/standard/move.wav',
    captureSound: 'assets/audio/standard/capture.wav',
    checkSound: 'assets/audio/standard/check.wav',
    promotionSound: 'assets/audio/standard/promote.wav',
    victorySound: 'assets/audio/standard/victory.wav',
    defeatSound: 'assets/audio/standard/defeat.wav',
    victoryAnimation: 'anim_victory_standard',
    promotionAnimation: 'anim_promote_standard',
    unlockAnimation: 'anim_unlock_standard',
  );

  static const highContrast = ArmyThemeManifest(
    armyId: 'high_contrast',
    kingName: 'High Contrast',
    armyName: 'High Contrast',
    targetElo: 0,
    kingPortrait: '',
    kingThumbnail: '',
    challengeBackground: '',
    profileBackground: '',
    boardBackground: '',
    whitePieceAssets: 'assets/chess/standard/white',
    blackPieceAssets: 'assets/chess/standard/black',
    profileAvatarAssets: 'assets/chess/standard',
    avatarFrame: 'frame_standard',
    primaryColor: Colors.black,
    secondaryColor: Colors.black,
    accentColor: AscendraColors.hcGold,
    lightSquare: AscendraColors.hcBoardLight,
    darkSquare: AscendraColors.hcBoardDark,
    boardBorder: Colors.white,
    selectedSquare: AscendraColors.hcGold,
    lastMoveHighlight: AscendraColors.hcGold,
    checkHighlight: Color(0xFFFF3333),
    moveSound: '',
    captureSound: '',
    checkSound: '',
    promotionSound: '',
    victorySound: '',
    defeatSound: '',
    victoryAnimation: 'none',
    promotionAnimation: 'none',
    unlockAnimation: 'none',
  );

  factory ArmyThemeManifest.fromJson(Map<String, dynamic> j) => ArmyThemeManifest(
        armyId: j['armyId'] as String,
        kingName: j['kingName'] as String,
        armyName: j['armyName'] as String,
        targetElo: j['targetElo'] as int,
        kingPortrait: j['kingPortrait'] as String? ?? '',
        kingThumbnail: j['kingThumbnail'] as String? ?? '',
        challengeBackground: j['challengeBackground'] as String? ?? '',
        profileBackground: j['profileBackground'] as String? ?? '',
        boardBackground: j['boardBackground'] as String? ?? '',
        whitePieceAssets: j['whitePieceAssets'] as String? ?? '',
        blackPieceAssets: j['blackPieceAssets'] as String? ?? '',
        profileAvatarAssets: j['profileAvatarAssets'] as String? ?? '',
        avatarFrame: j['avatarFrame'] as String? ?? 'frame_standard',
        primaryColor: parseHexColor(j['primaryColor'] as String? ?? '#28303D'),
        secondaryColor: parseHexColor(j['secondaryColor'] as String? ?? '#141821'),
        accentColor: parseHexColor(j['accentColor'] as String? ?? '#C9A646'),
        lightSquare: parseHexColor(j['lightSquare'] as String? ?? '#E4DCCB'),
        darkSquare: parseHexColor(j['darkSquare'] as String? ?? '#6B806E'),
        boardBorder: parseHexColor(j['boardBorder'] as String? ?? '#3E4A40'),
        selectedSquare: parseHexColor(j['selectedSquare'] as String? ?? '#E8D16B'),
        lastMoveHighlight: parseHexColor(j['lastMoveHighlight'] as String? ?? '#E8D16B'),
        checkHighlight: parseHexColor(j['checkHighlight'] as String? ?? '#D94A4A'),
        moveSound: j['moveSound'] as String? ?? '',
        captureSound: j['captureSound'] as String? ?? '',
        checkSound: j['checkSound'] as String? ?? '',
        promotionSound: j['promotionSound'] as String? ?? '',
        victorySound: j['victorySound'] as String? ?? '',
        defeatSound: j['defeatSound'] as String? ?? '',
        victoryAnimation: j['victoryAnimation'] as String? ?? 'anim_victory_standard',
        promotionAnimation: j['promotionAnimation'] as String? ?? 'anim_promote_standard',
        unlockAnimation: j['unlockAnimation'] as String? ?? 'anim_unlock_standard',
      );

  static Future<Map<String, ArmyThemeManifest>> loadAllFromAssets() async {
    try {
      final raw = await rootBundle.loadString('assets/config/army_themes.v1.json');
      return parseAll(raw);
    } catch (_) {
      return {'standard': standard};
    }
  }

  static Map<String, ArmyThemeManifest> parseAll(String rawJson) {
    final decoded = jsonDecode(rawJson) as Map<String, dynamic>;
    final out = <String, ArmyThemeManifest>{'standard': standard};
    for (final item in (decoded['themes'] as List<dynamic>)) {
      final t = ArmyThemeManifest.fromJson(item as Map<String, dynamic>);
      out[t.armyId] = t;
    }
    return out;
  }
}

/// Player's equipped cosmetic loadout — strictly separated from Army ownership.
/// New players default to the free starter appearance `starlight` (Jelly Slimes),
/// which is separate from Mochi and does NOT count toward the 27 collectible armies.
/// Never auto-equipped on unlock; previewable before equipping.
class EquippedCosmetics {
  final String avatarArmyId; // 'starlight', 'standard', or any unlocked armyId
  final Side avatarPieceColor; // white or black
  final Role avatarPieceRole; // king/queen/rook/bishop/knight/pawn (all 12 variants!)
  final String profileBackgroundId; // 'standard' or any unlocked armyId
  final String avatarFrameId; // 'frame_standard' | 'frame_gold' | 'frame_<armyId>'
  final String equippedRelicId; // any unlocked Relic tier ID
  final String? equippedTitle;
  final String equippedBoardThemeId; // 'standard' or any unlocked armyId
  final String equippedPieceSetId; // 'starlight', 'standard', or any unlocked armyId
  final String soundPackId;
  final String victoryAnimationId;
  final String promotionAnimationId;

  const EquippedCosmetics({
    this.avatarArmyId = 'starlight',
    this.avatarPieceColor = Side.white,
    this.avatarPieceRole = Role.king,
    this.profileBackgroundId = 'standard',
    this.avatarFrameId = 'frame_standard',
    this.equippedRelicId = 'relic_unranked',
    this.equippedTitle,
    this.equippedBoardThemeId = 'standard',
    this.equippedPieceSetId = 'starlight',
    this.soundPackId = 'starlight',
    this.victoryAnimationId = 'anim_victory_standard',
    this.promotionAnimationId = 'anim_promote_standard',
  });

  EquippedCosmetics copyWith({
    String? avatarArmyId,
    Side? avatarPieceColor,
    Role? avatarPieceRole,
    String? profileBackgroundId,
    String? avatarFrameId,
    String? equippedRelicId,
    String? equippedTitle,
    bool clearTitle = false,
    String? equippedBoardThemeId,
    String? equippedPieceSetId,
    String? soundPackId,
    String? victoryAnimationId,
    String? promotionAnimationId,
  }) {
    return EquippedCosmetics(
      avatarArmyId: avatarArmyId ?? this.avatarArmyId,
      avatarPieceColor: avatarPieceColor ?? this.avatarPieceColor,
      avatarPieceRole: avatarPieceRole ?? this.avatarPieceRole,
      profileBackgroundId: profileBackgroundId ?? this.profileBackgroundId,
      avatarFrameId: avatarFrameId ?? this.avatarFrameId,
      equippedRelicId: equippedRelicId ?? this.equippedRelicId,
      equippedTitle: clearTitle ? null : (equippedTitle ?? this.equippedTitle),
      equippedBoardThemeId: equippedBoardThemeId ?? this.equippedBoardThemeId,
      equippedPieceSetId: equippedPieceSetId ?? this.equippedPieceSetId,
      soundPackId: soundPackId ?? this.soundPackId,
      victoryAnimationId: victoryAnimationId ?? this.victoryAnimationId,
      promotionAnimationId: promotionAnimationId ?? this.promotionAnimationId,
    );
  }

  Map<String, dynamic> toJson() => {
        'avatarArmyId': avatarArmyId,
        'avatarPieceColor': avatarPieceColor == Side.white ? 'white' : 'black',
        'avatarPieceRole': avatarPieceRole.name,
        'profileBackgroundId': profileBackgroundId,
        'avatarFrameId': avatarFrameId,
        'equippedRelicId': equippedRelicId,
        'equippedTitle': equippedTitle,
        'equippedBoardThemeId': equippedBoardThemeId,
        'equippedPieceSetId': equippedPieceSetId,
        'soundPackId': soundPackId,
        'victoryAnimationId': victoryAnimationId,
        'promotionAnimationId': promotionAnimationId,
      };

  factory EquippedCosmetics.fromJson(Map<String, dynamic> j) => EquippedCosmetics(
        avatarArmyId: j['avatarArmyId'] as String? ?? 'standard',
        avatarPieceColor: j['avatarPieceColor'] == 'black' ? Side.black : Side.white,
        avatarPieceRole: Role.values.firstWhere(
          (r) => r.name == j['avatarPieceRole'],
          orElse: () => Role.king,
        ),
        profileBackgroundId: j['profileBackgroundId'] as String? ?? 'standard',
        avatarFrameId: j['avatarFrameId'] as String? ?? 'frame_standard',
        equippedRelicId: j['equippedRelicId'] as String? ?? 'relic_unranked',
        equippedTitle: j['equippedTitle'] as String?,
        equippedBoardThemeId: j['equippedBoardThemeId'] as String? ?? 'standard',
        equippedPieceSetId: j['equippedPieceSetId'] as String? ?? 'standard',
        soundPackId: j['soundPackId'] as String? ?? 'standard',
        victoryAnimationId: j['victoryAnimationId'] as String? ?? 'anim_victory_standard',
        promotionAnimationId: j['promotionAnimationId'] as String? ?? 'anim_promote_standard',
      );
}
