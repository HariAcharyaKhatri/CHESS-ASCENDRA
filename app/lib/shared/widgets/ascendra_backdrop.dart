import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_theme.dart';
import '../../state/app_state.dart';

String _brandAsset(BuildContext context, {bool splash = false}) {
  final shape = MediaQuery.orientationOf(context) == Orientation.portrait
      ? 'mobile'
      : 'desktop';
  final prefix = splash ? 'ascendra-launch' : 'ascendra';
  return 'assets/icons/$prefix-$shape.webp';
}

/// Minimal emerald ridge backdrop for lobby/onboarding screens only.
/// Gameplay and review boards intentionally omit it to stay distraction-free.
class LobbyBackground extends ConsumerWidget {
  final Widget child;
  const LobbyBackground({super.key, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final enabled = ref.watch(
      appStateProvider.select(
        (state) =>
            !state.highContrast &&
            (state.appThemeId == AscendraThemeId.obsidianEmerald ||
                state.appThemeId == AscendraThemeId.midnightBlue),
      ),
    );
    if (!enabled || MediaQuery.highContrastOf(context)) return child;
    return DecoratedBox(
      decoration: BoxDecoration(
        image: DecorationImage(
          image: AssetImage(_brandAsset(context)),
          fit: BoxFit.cover,
          alignment: Alignment.bottomCenter,
          opacity: 0.86,
        ),
      ),
      child: child,
    );
  }
}

/// Mounted only while preferences and the asset registry are being loaded.
/// No artificial startup delay.
class AscendraLaunch extends StatelessWidget {
  const AscendraLaunch({super.key});

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    final wide = MediaQuery.sizeOf(context).aspectRatio > 2.1;
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFF02151B),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              _brandAsset(context, splash: true),
              fit: wide ? BoxFit.fitHeight : BoxFit.cover,
              alignment: const Alignment(0, -0.5),
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
            SafeArea(
              child: Align(
                alignment: const Alignment(0, 0.86),
                child: SizedBox(
                  width: 124,
                  child: LinearProgressIndicator(
                    semanticsLabel: 'Loading Chess Ascendra',
                    value: still ? 1 : null,
                    color: const Color(0xFF86EDBA),
                    backgroundColor: const Color(0xFF243E42),
                    minHeight: 3,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
