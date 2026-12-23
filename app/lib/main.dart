import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'data/local/app_database.dart';
import 'domain/services/asset_resolver.dart';
import 'features/armies/army_screens.dart';
import 'features/home/home_and_play_screens.dart';
import 'features/onboarding/onboarding_screens.dart';
import 'features/profile/profile_and_settings_screens.dart';
import 'features/social/social_screens.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final config = await AppRegistryConfig.loadFromAssets();
  final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
    kingdomsPack: config.kingdomsPack,
    developmentPlaceholderMode: false,
  );
  final prefs = LocalPreferences();
  final database = LocalDriftDatabase();

  final boot = AppBootstrapData(
    config: config,
    resolver: resolver,
    database: database,
    prefs: prefs,
    darkMode: await prefs.getDarkMode(),
    onboarded: await prefs.getOnboarded(),
    autoRotate: await prefs.getAutoRotatePassAndPlay(),
    soundEnabled: await prefs.getSoundEnabled(),
    aiDepthCap: await prefs.getAiDepthCap(),
    backendUrl: await prefs.getBackendUrl(),
  );

  runApp(
    ProviderScope(
      overrides: [bootstrapProvider.overrideWithValue(boot)],
      child: const ChessAscendraApp(),
    ),
  );
}

final _router = GoRouter(
  initialLocation: '/',
  routes: [
    GoRoute(
      path: '/',
      builder: (_, _) => const _AppEntryGate(),
    ),
  ],
);

class _AppEntryGate extends ConsumerWidget {
  const _AppEntryGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final onboarded = ref.watch(appStateProvider.select((s) => s.onboarded));
    if (!onboarded) {
      return SplashIntroScreen(
        onContinue: () => ref.read(appStateProvider.notifier).completeOnboarding(),
      );
    }
    return const MainShell();
  }
}

class ChessAscendraApp extends ConsumerWidget {
  const ChessAscendraApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final darkMode = ref.watch(appStateProvider.select((s) => s.darkMode));
    final highContrast = ref.watch(appStateProvider.select((s) => s.highContrast));
    final animPolicy = ref.watch(appStateProvider.select((s) => s.animationPolicy));
    return MaterialApp.router(
      title: 'Chess Ascendra',
      debugShowCheckedModeBanner: false,
      theme: AscendraTheme.light(highContrast: highContrast),
      darkTheme: AscendraTheme.dark(highContrast: highContrast),
      themeMode: darkMode ? ThemeMode.dark : ThemeMode.light,
      themeAnimationDuration: animPolicy.normal,
      routerConfig: _router,
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        onOpenPlay: () => setState(() => _index = 1),
        onOpenArmies: () => setState(() => _index = 2),
        onOpenSocial: () => setState(() => _index = 3),
        onOpenProfile: () => setState(() => _index = 4),
      ),
      const PlayModeScreen(),
      const ArmiesScreen(),
      const SocialScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
          NavigationDestination(icon: Icon(Icons.sports_esports_outlined), selectedIcon: Icon(Icons.sports_esports), label: 'Play'),
          NavigationDestination(icon: Icon(Icons.shield_outlined), selectedIcon: Icon(Icons.shield), label: 'Armies'),
          NavigationDestination(icon: Icon(Icons.groups_outlined), selectedIcon: Icon(Icons.groups), label: 'Social'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'Profile'),
        ],
      ),
    );
  }
}
