import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../shared/widgets/ascendra_backdrop.dart';
import '../../shared/widgets/ascendra_logo.dart';
import '../../state/app_state.dart';
import '../profile/profile_and_settings_screens.dart';

class SplashIntroScreen extends ConsumerStatefulWidget {
  final VoidCallback onContinue;
  const SplashIntroScreen({super.key, required this.onContinue});

  @override
  ConsumerState<SplashIntroScreen> createState() => _SplashIntroScreenState();
}

class _SplashIntroScreenState extends ConsumerState<SplashIntroScreen> {
  int _step = 0;

  static const _pages = [
    (
      'Defeat. Unlock. Ascend.',
      'Conquer 27 unique Kings sequentially from Mochi (100 ELO) to Aetherion (3200 ELO) on themed battlefields.',
    ),
    (
      '27 Collectible Armies',
      'Unlock armies fairly through Conquest, Ascendra Points, or Veteran online games — zero Pay-to-Win.',
    ),
    (
      'Relics & Fair Competitive Play',
      'Earn Relics through verified ranked wins and climb the competitive Elo leaderboard.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final page = _pages[_step];
    final animPolicy = ref.watch(appStateProvider.select((s) => s.animationPolicy));

    return Scaffold(
      body: LobbyBackground(
        child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x55061B20), Color(0x8802151B)],
            ),
          ),
          child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(AscendraSpace.xl),
            child: Column(
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () {
                      ref.read(appStateProvider.notifier).completeOnboarding();
                      widget.onContinue();
                    },
                    child: const Text('Skip'),
                  ),
                ),
                const Spacer(),
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: animPolicy.reducedMotion ? 1.0 : 0.86, end: 1.0),
                  duration: animPolicy.splash,
                  curve: Curves.easeOutCubic,
                  builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                  child: const AscendraLogoMark(size: 132),
                ),
                const SizedBox(height: AscendraSpace.lg),
                const Text(
                  'CHESS ASCENDRA',
                  style: TextStyle(
                    letterSpacing: 2.8,
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AscendraColors.ivory,
                  ),
                ),
                const SizedBox(height: AscendraSpace.sm),
                Text(
                  page.$1,
                  textAlign: TextAlign.center,
                  style: AscendraTheme.serifStyle(context, fontSize: 28),
                ),
                const SizedBox(height: AscendraSpace.sm),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AscendraSpace.sm),
                  child: Text(
                    page.$2,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: Colors.grey.shade400, height: 1.45),
                  ),
                ),
                const SizedBox(height: AscendraSpace.xl),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(_pages.length, (i) {
                    return AnimatedContainer(
                      duration: animPolicy.fast,
                      width: i == _step ? 24 : 8,
                      height: 6,
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      decoration: BoxDecoration(
                        color: i == _step ? AscendraColors.gold : AscendraColors.borderDark,
                        borderRadius: BorderRadius.circular(AscendraRadii.pill),
                      ),
                    );
                  }),
                ),
                const Spacer(),
                if (_step < _pages.length - 1)
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () => setState(() => _step++),
                      child: const Text('Continue'),
                    ),
                  )
                else ...[
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: () async {
                        await ref.read(appStateProvider.notifier).continueAsLocalGuest();
                        if (context.mounted) widget.onContinue();
                      },
                      child: const Text('Start as Guest (Offline Ready)'),
                    ),
                  ),
                  const SizedBox(height: AscendraSpace.sm),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton(
                      onPressed: () async {
                        await Navigator.push(
                          context,
                          MaterialPageRoute(builder: (_) => const AuthScreen()),
                        );
                        await ref.read(appStateProvider.notifier).completeOnboarding();
                        widget.onContinue();
                      },
                      child: const Text('Sign In / Create Online Account'),
                    ),
                  ),
                ],
                const SizedBox(height: AscendraSpace.sm),
              ],
            ),
          ),
        ),
        ),
      ),
    );
  }
}
