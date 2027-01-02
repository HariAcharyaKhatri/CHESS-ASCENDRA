import 'dart:async';
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/config/app_config.dart';
import 'core/theme/app_theme.dart';
import 'data/local/app_database.dart';
import 'data/network/realtime_coordinator.dart';
import 'domain/services/asset_resolver.dart';
import 'domain/analysis/background_review_worker.dart';
import 'domain/updates/app_update_service.dart';
import 'features/armies/army_screens.dart';
import 'features/home/home_and_play_screens.dart';
import 'features/more/more_screen.dart';
import 'features/onboarding/onboarding_screens.dart';
import 'features/profile/profile_and_settings_screens.dart';
import 'features/social/social_screens.dart';
import 'features/updates/update_dialog.dart';
import 'shared/widgets/ascendra_backdrop.dart';
import 'state/app_state.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('[AscendraUncaught] $error');
    return true;
  };
  ErrorWidget.builder = (details) => Material(
        color: AscendraColors.bgDark,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: const [
                Icon(Icons.error_outline, color: AscendraColors.gold, size: 36),
                SizedBox(height: 10),
                Text(
                  'Display recovered from an unexpected error',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AscendraColors.ivory, fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      );
  runApp(const AscendraLaunch());
  final config = await AppRegistryConfig.loadFromAssets();
  final resolver = await PieceAssetResolver.fromFlutterAssetManifest(
    kingdomsPack: config.kingdomsPack,
    developmentPlaceholderMode: false,
  );
  final prefs = LocalPreferences();
  final database = LocalDriftDatabase();

  final savedThemeId = await prefs.getAppThemeId();
  final boot = AppBootstrapData(
    config: config,
    resolver: resolver,
    database: database,
    prefs: prefs,
    darkMode: savedThemeId != 'ivory_light',
    appThemeId: AscendraThemeIdMeta.fromKey(savedThemeId),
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

final _idleReviewRoutes = RouteObserver<ModalRoute<dynamic>>();
final _appRealtime = ValueNotifier<RealtimeCoordinator?>(null);
VoidCallback? _openSocialFromOverlay;

final _router = GoRouter(
  observers: [_idleReviewRoutes],
  navigatorKey: RealtimeCoordinator.rootNavigatorKey,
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
    final appThemeId = ref.watch(appStateProvider.select((s) => s.appThemeId));
    final highContrast = ref.watch(appStateProvider.select((s) => s.highContrast));
    final animPolicy = ref.watch(appStateProvider.select((s) => s.animationPolicy));
    final activeTheme = AscendraTheme.fromPaletteId(appThemeId, highContrast: highContrast);
    return MaterialApp.router(
      title: 'Chess Ascendra',
      debugShowCheckedModeBanner: false,
      theme: activeTheme,
      darkTheme: activeTheme,
      themeMode: appThemeId.isLight ? ThemeMode.light : ThemeMode.dark,
      themeAnimationDuration: animPolicy.normal,
      routerConfig: _router,
      builder: (context, child) => ValueListenableBuilder<RealtimeCoordinator?>(
        valueListenable: _appRealtime,
        builder: (context, coordinator, _) => GlobalChallengeHost(
          coordinator: coordinator,
          onOpenSocial: () {
            if (!AppUpdateService.isInActiveGame) _openSocialFromOverlay?.call();
          },
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class MainShell extends StatefulWidget {
  const MainShell({super.key});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends MainShellControllerMixin<MainShell> with WidgetsBindingObserver, RouteAware {
  int _index = 0;
  bool _updateCheckStarted = false;
  RealtimeCoordinator? _realtime;
  Timer? _offlineRecovery;
  bool _recoveryPending = false;
  ProviderSubscription<AppState>? _challengePreferenceSubscription;
  BackgroundReviewWorker? _backgroundReview;
  ModalRoute<dynamic>? _observedRoute;
  bool _routeVisible = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A failed startup probe must recover without requiring an app restart.
    // Keep retries bounded and avoid interrupting active games or background work.
    _offlineRecovery = Timer.periodic(const Duration(seconds: 20), (_) async {
      if (!mounted || _recoveryPending || AppUpdateService.isInActiveGame ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      if (container.read(appStateProvider).backendOnline) return;
      _recoveryPending = true;
      try {
        await container.read(appStateProvider.notifier).pingBackend();
      } finally {
        _recoveryPending = false;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkForAppUpdate();
      _initRealtime();
      _initBackgroundReview();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != _observedRoute) {
      _idleReviewRoutes.unsubscribe(this);
      _observedRoute = route;
      if (route != null) _idleReviewRoutes.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    _routeVisible = false;
    _backgroundReview?.interrupt();
  }

  @override
  void didPopNext() { _routeVisible = true; _realtime?.reconcileState(); }

  void _initBackgroundReview() {
    if (!mounted || _backgroundReview != null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    _backgroundReview = BackgroundReviewWorker(
      api: container.read(appStateProvider.notifier).apiClient,
      isAllowed: () {
        if (!mounted || !_routeVisible || _observedRoute?.isCurrent != true ||
            AppUpdateService.isInActiveGame) { return false; }
        final app = container.read(appStateProvider);
        return app.sessionActive && !app.isGuest && app.appPreferences['reviewAutoStart'] != false;
      },
    )..start();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _backgroundReview?.setForeground(false);
    }
  }

  void _initRealtime() {
    if (!mounted || _realtime != null) return;
    final container = ProviderScope.containerOf(context, listen: false);
    final api = container.read(appStateProvider.notifier).apiClient;
    final rt = RealtimeCoordinator(
      apiClient: api,
      timeControlsProvider: () => container.read(bootstrapProvider).config.timeControls,
      challengeNotificationsEnabled: () {
        final app = container.read(appStateProvider);
        final owner = container.read(appStateProvider.notifier).localOwnerKey;
        return api.authenticatedUserId != null &&
            owner == 'user:${api.authenticatedUserId}' &&
            app.sessionActive &&
            app.appPreferences['notifyChallenges'] != false;
      },
    );
    _challengePreferenceSubscription = container.listen(appStateProvider,
      (_, _) => rt.reconcileChallengeNotifications());
    setState(() => _realtime = rt);
    _appRealtime.value = rt;
    _openSocialFromOverlay = () {
      if (!mounted || AppUpdateService.isInActiveGame) return;
      RealtimeCoordinator.rootNavigatorKey.currentState?.popUntil((route) => route.isFirst);
      selectTab(3);
    };
    rt.start();
  }

  Future<void> _checkForAppUpdate() async {
    if (_updateCheckStarted || !mounted || AppUpdateService.isInActiveGame) return;
    _updateCheckStarted = true;
    final container = ProviderScope.containerOf(context, listen: false);
    final notifier = container.read(appStateProvider.notifier);
    final scope = await notifier.initialLocalHydration;
    if (!mounted || scope == null) return;
    bool allowed() => mounted && _routeVisible &&
        _observedRoute?.isCurrent == true &&
        !AppUpdateService.isInActiveGame &&
        notifier.permitsAutomaticUpdate(scope);
    if (!allowed()) return;
    final res = await AppUpdateService().checkForUpdates();
    if (!mounted || !allowed() || res == null || !res.hasUpdate) return;
    if (AppUpdateService.isDismissedThisSession(res.latest.tag)) return;
    await showUpdateDialog(context, update: res);
  }

  @override
  void dispose() {
    _offlineRecovery?.cancel();
    _backgroundReview?.dispose();
    _idleReviewRoutes.unsubscribe(this);
    if (identical(_appRealtime.value, _realtime)) {
      _appRealtime.value = null;
      _openSocialFromOverlay = null;
    }
    _challengePreferenceSubscription?.close();
    _realtime?.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _backgroundReview?.setForeground(state == AppLifecycleState.resumed);
    if (RealtimeCoordinator.shouldSetBackground(state)) {
      _realtime?.setForeground(false);
      if (state == AppLifecycleState.paused) {
        final boot = ProviderScope.containerOf(context, listen: false).read(bootstrapProvider);
        boot.resolver.atlasCache.evictUnused();
      }
    } else if (RealtimeCoordinator.shouldSetForeground(state)) {
      _realtime?.setForeground(true);
      if (mounted && !AppUpdateService.isInActiveGame) {
        final container = ProviderScope.containerOf(context, listen: false);
        if (!container.read(appStateProvider).backendOnline) {
          unawaited(container.read(appStateProvider.notifier).pingBackend());
        }
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    final boot = ProviderScope.containerOf(context, listen: false).read(bootstrapProvider);
    boot.resolver.atlasCache.evictUnused();
  }

  @override
  void selectTab(int index) {
    setState(() => _index = index.clamp(0, 4));
  }

  void _openProfile() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ProfileScreen(realtime: _realtime)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      HomeScreen(
        onOpenPlay: () => selectTab(1),
        onOpenKingdoms: () => selectTab(2),
        onOpenSocial: () => selectTab(3),
        onOpenProfile: _openProfile,
        realtime: _realtime,
      ),
      PlayModeScreen(realtime: _realtime),
      const KingdomsScreen(),
      SocialScreen(realtime: _realtime),
      MoreScreen(
        onOpenProfile: _openProfile,
        onOpenSocial: () => selectTab(3),
      ),
    ];

    return Scaffold(
      body: IndexedStack(index: _index, children: pages),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor, width: 0.8),
          ),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: selectTab,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.home_outlined),
              selectedIcon: Icon(Icons.home_rounded),
              label: 'Home',
            ),
            NavigationDestination(
              icon: Icon(Icons.sports_esports_outlined),
              selectedIcon: Icon(Icons.sports_esports_rounded),
              label: 'Play',
            ),
            NavigationDestination(
              icon: Icon(Icons.workspace_premium_outlined),
              selectedIcon: Icon(Icons.workspace_premium_rounded),
              label: 'Kingdoms',
            ),
            NavigationDestination(
              icon: Icon(Icons.groups_outlined),
              selectedIcon: Icon(Icons.groups_rounded),
              label: 'Social',
            ),
            NavigationDestination(
              icon: Icon(Icons.menu_rounded),
              selectedIcon: Icon(Icons.menu_open_rounded),
              label: 'More',
            ),
          ],
        ),
      ),
    );
  }
}
