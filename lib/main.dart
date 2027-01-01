import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:audio_service/audio_service.dart' as svc;
import 'services/playback/mine_audio_handler.dart';
import 'services/playback/car_browser.dart';
import 'dart:async';
import 'services/move/app_move.dart';
import 'widgets/update/move_sheet.dart';

import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'design/glass/chrome_glass.dart';
import 'design/tokens/system_ui.dart';
import 'services/app_platform.dart';
import 'services/backup/backup_service.dart';
import 'services/lock_screen/lock_screen_service.dart';
import 'services/network_service.dart';
import 'services/update/update_service.dart';
import 'widgets/update/update_coordinator.dart';
import 'services/session/session_store.dart';
import 'package:video_player_win/video_player_win.dart';

import 'core/navigation/root_navigator.dart';
import 'core/navigation/search_stage.dart';
import 'core/navigation/shell_back.dart';
import 'core/navigation/tab_scroll.dart';
import 'core/perf_trace.dart';
import 'providers/lyrics_hiding.dart';
import 'providers/mini_player_visibility.dart';
import 'services/moments/moments_controller.dart';
import 'providers/music_provider.dart';
import 'providers/theme_provider.dart';
import 'm3/components/m3_nav_bar.dart';
import 'm3/pages/home/m3_discover_page.dart';
import 'm3/pages/home/m3_explore_page.dart';
import 'm3/player/m3_mini_bar.dart';
import 'm3/player/m3_mini_host.dart';
import 'm3/components/m3_tab_stack.dart';
import 'm3/theme/m3_theme.dart';
import 'package:palette_generator/palette_generator.dart';
import 'theme/amoled_theme.dart';
import 'presentation/home/home_view_mode.dart';
import 'presentation/welcome/welcome_gate.dart';
import 'services/welcome/welcome_store.dart';
import 'services/audio_output_service.dart';
import 'providers/accent_controller.dart';
import 'services/deep_link_service.dart';
import 'screens/search_screen.dart';
import 'widgets/themed_artist_detail_screen.dart';
import 'widgets/themed_playlist_detail_screen.dart';
import 'theme/app_font.dart';
import 'theme/glass_theme.dart';
import 'services/auth_service.dart';
import 'services/equalizer_service.dart'; // Equalizer
import 'services/image_cache_repair.dart';
import 'presentation/explore/explore_screen.dart';
import 'services/explore/explore_controller.dart';
import 'services/explore/explore_memory.dart';
import 'widgets/themed_nav_bar.dart';
import 'widgets/themed_home_screen.dart';
import 'widgets/themed_search_screen.dart';
import 'widgets/fade_indexed_stack.dart';
import 'widgets/themed_library_screen.dart';
import 'widgets/global_music_overlay.dart'; // Import Global Overlay
import 'widgets/ambient_backdrop.dart';
import 'widgets/edge_scrim.dart';
import 'widgets/covered_gate.dart';
import 'widgets/search_reveal_probe.dart';

class AppColors {
  static const Color background = Colors.black; // Pure black AMOLED canvas
  static const Color onBackground = Colors.white;

  static const Color spotifyGreen = Color(0xFF1DB954);
}

/// One thing the first frame needs. It never throws: a step that fails is
/// reported, and the app starts without it.
Future<void> _startupStep(
  String library,
  String context,
  Future<void> Function() body,
) async {
  try {
    await body();
  } catch (e, s) {
    FlutterError.reportError(FlutterErrorDetails(
      exception: e,
      stack: s,
      library: library,
      context: ErrorDescription(context),
    ));
  }
}

// audio_service can start the shared engine before there is an Activity.
// Wait only for the phone UI and plugins which require that Activity.
Future<void> _phoneReady() async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  final state = WidgetsBinding.instance.lifecycleState;
  if (state != null && state != AppLifecycleState.detached) return;
  final ready = Completer<void>();
  final listener = AppLifecycleListener(onStateChange: (state) {
    if (state != AppLifecycleState.detached && !ready.isCompleted) {
      ready.complete();
    }
  });
  await ready.future;
  listener.dispose();
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Opt-in only (--dart-define=PERF_TRACE=true). No-op in every normal build.
  PerfTrace.install();
  final phone = _phoneReady();
  await AppPlatform.loadIdentity();

  // Who sees the welcome is read off preferences as they were at launch, so this
  // is asked first and answered before anything below may write to them.
  final welcomeStore = WelcomeStore();
  final preferencesAtLaunch = welcomeStore.readLaunch();

  // Warm the glass shader programs to disk-backed RAM before the first frame.
  //
  // This was never called, so the nav bar and mini player compiled their
  // shaders lazily on first paint - the first glass surface in the app was the
  // one that stuttered. It is documented as pure disk-to-RAM I/O with no GPU
  // work, so it overlaps with the media session and the saved sign-in below:
  // none of the three needs another, and runApp waits for the slowest instead
  // of for their sum.
  //
  // initialize() is also what installs the package's accessibility bridge
  // (Reduce Motion / High Contrast). Without it, glass animates even when the
  // user has asked the OS for less motion.
  final shaders = phone.then((_) => _startupStep(
    'mine_music/glass',
    // Non-fatal. Worst case the first glass surface compiles on first paint.
    'while pre-warming glass shaders',
    () => lgw.LiquidGlassWidgets.initialize(),
  ));

  // Framework errors reach logcat through this hook. Without it a widget
  // assertion only ever appears in the on-screen banner, with no stack, which
  // makes it unreproducible outside the device it happened on.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    debugPrintSynchronously(
        'APP_FATAL ${details.exceptionAsString()}\n${details.stack}');
  };
  
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
    WindowsVideoPlayer.registerWith();
  }
  
  // 120 Hz: requested natively in MainActivity.requestHighRefreshRate().
  unawaited(phone.then((_) => SystemChrome.setPreferredOrientations(
      [DeviceOrientation.portraitUp])));
  
  var atLaunch = await preferencesAtLaunch;
  // A restore from a backup that was cut short is finished before anything
  // else reads preferences.
  await BackupService().recover();
  // A car or a headset can start the new app with no screen to ask on. It
  // plays, and the question waits for the phone.
  final asks = AppPlatform.launchMove == 'offer'
      ? await phone
              .then((_) => true)
              .timeout(const Duration(seconds: 3), onTimeout: () => false) &&
          await AppMove().shouldOffer
      : AppPlatform.launchMove.isNotEmpty;
  if (asks) {
    await phone;
    await moveBeforeWelcome(AppPlatform.launchMove);
    atLaunch = await welcomeStore.readLaunch();
  }

  // These two are initialised separately on purpose. Sharing one try/catch
  // meant a failing EqualizerService reported itself as an audio init failure,
  // and a failing JustAudioBackground.init - no media session, so the player
  // cannot start - was only ever debugPrint'd, which release builds strip.
  // The result was a cold start with a silently broken session and nothing on
  // screen to explain why nothing played.
  final mediaSession = _startupStep(
    'mine_music/audio',
    'while setting up the media session',
    () async {
      // The media session. One handler over however many decks the engine runs
      // (a crossfade needs two; just_audio_background supports one).
      MineAudioHandler.shared = await svc.AudioService.init(
        builder: () => MineAudioHandler(waitForPlayer: true),
        config: svc.AudioServiceConfig(
          androidBrowsableRootExtras: carRootExtras,
          androidNotificationChannelId:
              '${AppPlatform.applicationId}.channel.audio',
          androidNotificationChannelName: 'Music Playback',
          androidNotificationOngoing: true,
        ),
      );
    },
  );

  // Not waited for: the first frame does not show the equalizer, and it applies
  // itself to whatever is playing when its probe of the phone's effects is back.
  unawaited(phone.then((_) => EqualizerService().initialize()).catchError((Object e) {
    debugPrint('EqualizerService init failed (non-fatal): $e');
  }));

  // Before the pictures of the first screen are asked for, if it can.
  unawaited(repairImageCache());

  // Edge to edge, both system bars see-through (design/tokens/system_ui.dart).
  unawaited(phone.then((_) => setUpSystemBars()));
  
  // Restore the saved session BEFORE the first MusicProvider is constructed.
  //
  // `MusicProvider`'s `AuthSessionReset` reads `AuthService().isLoggedIn` in its
  // constructor to decide whether a later change is a real identity flip.
  // If the cookies were still sitting unread in
  // preferences at that point, it would latch "anonymous", and the restore
  // would then register as a login: reset the InnerTube session, clear the
  // stream cache, and refetch the feed on every cold start.
  //
  // This is why the session appeared to be forgotten after a restart - `init()`
  // existed but had no call site anywhere in the app.
  final signIn = _startupStep(
    'mine_music/auth',
    'while restoring the saved session',
    () => AuthService().init(),
  );

  // Load the theme BEFORE the first frame. It used to load in a post-frame
  // callback, so a listener who had chosen pure black saw one frame (and, with
  // the fade, a short animation) of the album-art backdrop on every cold start
  // before it went black. It swallows its own errors and falls back to the
  // defaults.
  final themeProvider = ThemeProvider();

  // Persist and restore the session (what was playing, which tab). Switched on
  // here and nowhere else, so tests and previews never write preferences.
  // preload is a couple of small reads; the heavy part (the queue) is read
  // later, by the provider, off the critical path.
  SessionStore.instance.enable();
  ExploreMemory.instance.enable();
  final welcomeDecided = phone.then((_) => WelcomeController.forLaunch(
    welcomeStore,
    atLaunch,
    openedByLink: () => DeepLinkService().openedByLink(),
  ));
  final appearance = phone.then((_) => themeProvider.initialize());
  await Future.wait<void>([
    mediaSession,
    signIn,
    SessionStore.instance.preload(),
    LyricsHiding.instance.load(),
    MiniPlayerVisibility.instance.load(),
  ]);

  // A browser may be the only client. Start playback services independently
  // of the first phone frame, then share the same provider with the widget tree.
  final accent = AccentController();
  final music = MusicProvider(accentController: accent, phoneReady: phone);
  await phone;
  await Future.wait<void>([
    shaders,
    appearance,
    MomentsController.instance.load(askYear: false),
    welcomeDecided,
  ]);
  MomentsController.instance.start();
  final welcome = await welcomeDecided;
  runApp(
    // Wrap outside MaterialApp: `brightnessResolver` is invoked with a context
    // from inside it, so the glass shader reads the app's Theme rather than the
    // raw OS brightness. Without it, glass shadows and borders disappear
    // whenever the app theme and the system theme disagree.
    lgw.LiquidGlassWidgets.wrap(
      brightnessResolver: Theme.maybeBrightnessOf,
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => accent, lazy: false),
          ChangeNotifierProvider(create: (_) => music, lazy: false),
          // The player over the lock screen (off by default): tells the native
          // side its settings and the current lyrics.
          Provider<LockScreenService>(
            lazy: false,
            create: (context) =>
                LockScreenService(music: context.read<MusicProvider>())..start(),
            dispose: (_, service) => service.dispose(),
          ),
          ChangeNotifierProvider(create: (context) => AuthService()),
          ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
          ChangeNotifierProvider(
            create: (context) => AudioOutputService()..init(),
          ),
          // Per-section Home layout choices (rows vs cards). Reads and writes
          // its own preferences key, so it loads lazily rather than needing an
          // init step in main() before the first frame.
          ChangeNotifierProvider(
            create: (context) => HomeViewModeStore(),
          ),
          // Software updates (GitHub releases): the state machine behind
          // Settings > Software update and the update sheets. Loads lazily; the
          // UpdateCoordinator starts it after the first frame.
          ChangeNotifierProvider(
            create: (context) => UpdateService(
              onlineChanges: () => NetworkService().onConnectivityChanged,
            ),
          ),
        ],
        child: MyApp(welcome: welcome),
      ),
    ),
  );
}

/// The app theme while Material You is on. Shared widgets (sheets, the bottom
/// buttons, the backdrop) still read the two glass-era extensions.
ThemeData materialYouTheme(
  ThemeProvider themes, {
  required Brightness platform,
  required Color accent,
  required GlassRendering glassRendering,
  PaletteGenerator? palette,
}) {
  final theme = M3Theme.build(
    scheme: themes.m3Scheme(
        platform: platform, accent: accent, palette: palette),
    black: themes.m3Black,
  );
  return theme.copyWith(extensions: [
    ...theme.extensions.values,
    AmoledTheme(enabled: themes.m3Black),
    ChromeGlassTheme(rendering: glassRendering),
  ]);
}

class MyApp extends StatefulWidget {
  const MyApp({super.key, this.welcome});

  /// Null: never a welcome.
  final WelcomeController? welcome;

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> {
  final DeepLinkService _deepLinks = DeepLinkService();
  StreamSubscription<DeepLink>? _deepLinkSub;

  /// A link that arrives during the welcome waits for the app.
  late final DeepLinkHold _links = DeepLinkHold(
    ready: () =>
        rootNavigatorKey.currentState != null &&
        !(widget.welcome?.firstRun ?? false),
    open: _openDeepLink,
  );

  void _welcomeChanged() {
    // The app's navigator is there from the next frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _links.flush();
    });
  }

  @override
  void initState() {
    super.initState();
    widget.welcome?.addListener(_welcomeChanged);
    // Initialize theme + accent providers
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Provider.of<ThemeProvider>(context, listen: false).initialize();
      Provider.of<AccentController>(context, listen: false).initialize();
      Provider.of<HomeViewModeStore>(context, listen: false).initialize();
      // The equalizer follows the phone's output (speaker / wired / Bluetooth).
      EqualizerService().bindOutput(Provider.of<AudioOutputService>(context, listen: false));
      _deepLinks.start();
      _deepLinkSub = _deepLinks.links.listen(_handleDeepLink);
    });
  }

  void _handleDeepLink(DeepLink link) {
    // Someone following a link has finished looking at the introduction again.
    widget.welcome?.endReplay();
    _links.add(link);
  }

  void _openDeepLink(DeepLink link) {
    final navigator = rootNavigatorKey.currentState;
    if (navigator == null) return;
    final provider = Provider.of<MusicProvider>(context, listen: false);
    final navContext = rootNavigatorKey.currentContext;
    if (navContext == null) return;

    switch (link.route) {
      case DeepLinkRoute.track:
        provider.playTrackById(link.id!);
        break;
      case DeepLinkRoute.album:
        Navigator.push(
          navContext,
          MaterialPageRoute(
            builder: (_) => ThemedPlaylistDetailScreen(
              playlistId: link.id!,
              playlistName: 'Album',
              searchAlbumByName: true,
            ),
          ),
        );
        break;
      case DeepLinkRoute.playlist:
        Navigator.push(
          navContext,
          MaterialPageRoute(
            builder: (_) => ThemedPlaylistDetailScreen(
              playlistId: link.id!,
              playlistName: 'Playlist',
            ),
          ),
        );
        break;
      case DeepLinkRoute.artist:
        provider.navigateToArtistById(link.id!).then((_) {
          if (!navContext.mounted) return;
          final artist = provider.currentArtistDetails;
          if (artist == null) return;
          Navigator.push(
          navContext,
            MaterialPageRoute(
              builder: (_) => ThemedArtistDetailScreen(
                artistId: artist.id,
                artistName: artist.name,
                artistImage: artist.imageUrl,
              ),
            ),
          );
        });
        break;
      case DeepLinkRoute.search:
        // Search lives as an overlay on MainScreen; push a dedicated search
        // route instead of a named route that doesn't exist.
        Navigator.push(
          navContext,
          MaterialPageRoute(
            builder: (_) => ThemedSearchScreen(initialQuery: link.query),
          ),
        );
        break;
      case DeepLinkRoute.nowPlaying:
        if (provider.currentTrack != null) {
          provider.setPlayerExpanded(true);
        }
        break;
    }
  }

  @override
  void dispose() {
    widget.welcome?.removeListener(_welcomeChanged);
    _deepLinkSub?.cancel();
    _deepLinks.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = context.watch<AccentController>().accent;
    // Selected, not watched: only this one flag rebuilds the app's theme, not
    // every unrelated ThemeProvider change.
    final amoled = context.select<ThemeProvider, bool>((t) => t.isAmoled);
    // Material You builds its own ThemeData below.
    final materialYou =
        context.select<ThemeProvider, bool>((t) => t.isMaterialYou);
    final glassRendering =
        context.select<ThemeProvider, GlassRendering>((t) => t.glassRendering);
    // The font setting (Settings > Appearance): watched so a change rebuilds
    // the theme, and with it every style that inherits from it.
    context.select<ThemeProvider, (String, int)>((t) => (t.fontFamily, t.fontWeightDelta));
    final baseTextTheme = AppFont.textTheme(Theme.of(context).textTheme, shiftWeights: false);
    final textTheme = AppFont.shiftTextTheme(baseTextTheme.copyWith(
      headlineLarge: baseTextTheme.headlineLarge?.copyWith(fontSize: 32, fontWeight: FontWeight.bold, color: Colors.white),
      headlineMedium: baseTextTheme.headlineMedium?.copyWith(fontSize: 28, fontWeight: FontWeight.bold, color: Colors.white),
      headlineSmall: baseTextTheme.headlineSmall?.copyWith(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.white),
      titleLarge: baseTextTheme.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w600, color: Colors.white),
      titleMedium: baseTextTheme.titleMedium?.copyWith(fontSize: 18, fontWeight: FontWeight.w600, color: Colors.white),
      titleSmall: baseTextTheme.titleSmall?.copyWith(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white),
      bodyLarge: baseTextTheme.bodyLarge?.copyWith(fontSize: 16, color: Colors.white.withValues(alpha: 0.87)),
      bodyMedium: baseTextTheme.bodyMedium?.copyWith(fontSize: 14, color: Colors.white.withValues(alpha: 0.70)),
      bodySmall: baseTextTheme.bodySmall?.copyWith(fontSize: 12, color: Colors.white.withValues(alpha: 0.60)),
      labelLarge: baseTextTheme.labelLarge?.copyWith(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white),
    ));

    final ThemeData theme;
    if (!materialYou) {
      theme = GlassTheme.build(accent,
          textTheme: textTheme,
          amoled: amoled,
          glassRendering: glassRendering);
    } else {
      // Rebuild when what the Material You colours come from changes.
      final source = context.select<ThemeProvider,
          (M3ColorSource, M3Appearance, Object?)>((t) =>
          (t.m3EffectiveSource, t.m3Appearance, t.systemPalette));
      theme = materialYouTheme(
        context.read<ThemeProvider>(),
        platform: MediaQuery.platformBrightnessOf(context),
        accent: accent,
        glassRendering: glassRendering,
        palette: source.$1 == M3ColorSource.albumArt
            ? context.select<MusicProvider, PaletteGenerator?>(
                (p) => p.paletteGenerator)
            : null,
      );
    }

    return MaterialApp(
      navigatorKey: rootNavigatorKey, // Assigned Key
      navigatorObservers: [AppRouteObserver.instance],
      debugShowCheckedModeBanner: false,
      theme: theme,
      // Integrate Global Music Overlay here.
      //
      // The transparency Material is required, not cosmetic: liquid_glass_widgets
      // ships no Material ancestor of its own, and under MaterialApp a bare Text
      // with no Material above it renders with debug yellow underlines. It paints
      // nothing, so the ambient canvas behind every screen still shows through.
      builder: (context, child) {
        return SystemBarsStyle(
          light: theme.brightness == Brightness.light,
          child: Material(
            type: MaterialType.transparency,
            // A fresh install sees the welcome alone (see WelcomeGate).
            child: WelcomeGate(
              controller: widget.welcome,
              // UpdateCoordinator checks for an update after the first frame
              // and, politely, tells you about it once.
              app: (context, covered) => UpdateCoordinator(
                hold: covered,
                child: GlobalMusicOverlay(child: child!),
              ),
            ),
          ),
        );
      },
      home: const MainScreen(),
    );
  }
}

class ThemedExploreScreen extends StatefulWidget {
  const ThemedExploreScreen({super.key, this.isActive = false});

  final bool isActive;

  @override
  State<ThemedExploreScreen> createState() => _ThemedExploreScreenState();
}

class _ThemedExploreScreenState extends State<ThemedExploreScreen> {
  ExploreController? _controller;

  @override
  Widget build(BuildContext context) {
    if (context.select<ThemeProvider, bool>((t) => t.isMaterialYou)) {
      if (_controller != null) {
        // Glass was here, whose feed hides the player.
        _controller = null;
        final music = context.read<MusicProvider>();
        WidgetsBinding.instance
            .addPostFrameCallback((_) => music.setHideMiniPlayer(false));
      }
      return M3ExplorePage(
        isActive: widget.isActive,
        discover: (_) => const M3DiscoverPage(),
      );
    }
    return ChangeNotifierProvider<ExploreController>(
      create: (ctx) {
        final c = bootstrapExploreController(ctx, autoStart: false);
        _controller = c;
        if (widget.isActive) {
          c.start(seed: ctx.read<MusicProvider>().currentTrack);
        }
        return c;
      },
      child: ExploreScreen(embedded: true, isActive: widget.isActive),
    );
  }
}

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  // Home or Library, whichever the listener left on. Explore is never restored
  // into: it takes over the player and starts a session of its own, which is not
  // something an app should do unannounced.
  int _currentIndex = SessionStore.instance.ui.tab == 2 ? 2 : 0;
  bool _searchMode = false;
  bool _searchSuspended = false;
  final TextEditingController _searchController = TextEditingController();

  /// Where the open search is (filter, scope, scroll), for the way back from a
  /// result. One per search: closing it starts the next one fresh.
  PageStorageBucket _searchPlace = PageStorageBucket();
  final FocusNode _searchFocus = FocusNode();
  late final lgw.GlassTabBarMinimizeController _minimizeController;
  late final ValueNotifier<({int index, bool searchMode})> _tabState;

  /// True while the opaque search overlay has fully landed over the tab pages,
  /// so they are neither painted nor ticked. Switched on when the overlay's
  /// entry finishes (see [SearchRevealProbe]) and off by [_exitSearch], in the
  /// same frame the overlay starts to leave.
  final ValueNotifier<bool> _searchCovered = ValueNotifier(false);

  /// Search as a page of the shell's navigator, once its overlay has landed.
  final SearchStage _searchStage = SearchStage();

  /// Carries the search screen between the overlay and its page.
  final GlobalKey _searchScreenKey = GlobalKey(debugLabel: 'search');

  /// Which opening of the overlay may draw the screen; one that is fading out
  /// may outlive the next.
  final ValueNotifier<int> _searchEntry = ValueNotifier(0);

  /// What each tab scrolls, in the tabs' order.
  final List<TabScroll> _scrolls = List.generate(3, (_) => TabScroll());
  final BarTap _barTap = BarTap();

  /// Counts the taps on the tab already shown: the bar unfolds on each.
  int _retaps = 0;

  /// Search is open, but behind a page.
  bool get _searchAway => _searchSuspended || _searchStage.covered.value;

  @override
  void initState() {
    super.initState();
    _tabState = ValueNotifier((index: _currentIndex, searchMode: false));
    _minimizeController = lgw.GlassTabBarMinimizeController(
      behavior: lgw.GlassBarMinimizeBehavior.onScrollDown,
    );
    // The shell's PopScope must know, at the moment back is pressed, whether a
    // page is open on the nested navigator. This screen does not rebuild when
    // one is pushed, so it listens.
    ShellPageTracker.canPop.addListener(_onShellPagesChanged);
    _searchStage.covered.addListener(_onShellPagesChanged);
    MiniPlayerVisibility.instance.addListener(_onMiniPlayer);
  }

  /// The mini player was put away, brought back or chosen differently.
  void _onMiniPlayer() {
    if (mounted) setState(() {});
  }

  bool _shellSyncScheduled = false;

  /// Observers fire inside the navigator's own update, where setState is not
  /// allowed; a route change animates, so the next frame is soon enough.
  void _onShellPagesChanged() {
    if (!mounted || _shellSyncScheduled) return;
    _shellSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _shellSyncScheduled = false;
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    ShellPageTracker.canPop.removeListener(_onShellPagesChanged);
    MiniPlayerVisibility.instance.removeListener(_onMiniPlayer);
    _searchStage.dispose();
    _searchEntry.dispose();
    _tabState.dispose();
    _searchCovered.dispose();
    _minimizeController.dispose();
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  /// A tap on the bar. On the tab already shown, with nothing open over it,
  /// the page goes back to its top.
  void _onTabTapped(int index) {
    final again = index == _currentIndex && _nothingOverTab;
    _onItemTapped(index);
    if (again) _barTap.run(_backToTop);
  }

  bool get _nothingOverTab =>
      !_searchMode && !(mainNavigatorKey.currentState?.canPop() ?? false);

  void _backToTop() {
    if (!mounted) return;
    setState(() => _retaps++);
    _minimizeController.expand();
    // Glass's Explore is a feed that plays the card it rests on: taking it to
    // the first one would start a song.
    if (_currentIndex == 1 && !context.read<ThemeProvider>().isMaterialYou) {
      return;
    }
    _scrolls[_currentIndex].toTop(context);
  }

  /// Shows [index] over whatever is open: for back, and for pages that send
  /// the listener to a tab.
  void _onItemTapped(int index) {
    // Before the pages go: search must not come back as they leave.
    if (_searchMode) _exitSearch();
    final mainNav = mainNavigatorKey.currentState;
    if (mainNav != null && mainNav.canPop()) {
      mainNav.popUntil((route) => route.isFirst);
    }
    if (_currentIndex == index) return;
    _minimizeController.expand();
    final wasExplore = _currentIndex == 1;
    final isExplore = index == 1;
    setState(() => _currentIndex = index);
    _tabState.value = (index: index, searchMode: false);
    final session = SessionStore.instance;
    unawaited(session.saveUi(session.ui.copyWith(tab: index == 1 ? 0 : index)));
    // Glass explores by playing, a page for each song. Material You lists.
    if (isExplore && !context.read<ThemeProvider>().isMaterialYou) {
      context.read<MusicProvider>().setHideMiniPlayer(true);
    } else if (wasExplore) {
      context.read<MusicProvider>().setHideMiniPlayer(false);
    }
  }

  void _enterSearch() {
    HapticFeedback.lightImpact();
    _minimizeController.expand();
    // Again from a page above search: it comes in over that page.
    _searchStage.lift();
    _searchEntry.value++;
    setState(() {
      _searchMode = true;
      _searchSuspended = false;
    });
    _tabState.value = (index: _currentIndex, searchMode: true);
    Future.delayed(const Duration(milliseconds: 180), () {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _exitSearch() {
    HapticFeedback.lightImpact();
    _searchFocus.unfocus();
    // Behind a page there is nothing to fade out, and the page must not be
    // faded over.
    if (_searchAway) _searchEntry.value++;
    _searchStage.lift();
    _searchController.clear();
    _searchPlace = PageStorageBucket();
    Provider.of<MusicProvider>(context, listen: false).clearSearchResults();
    _minimizeController.expand();
    _searchCovered.value = false;
    setState(() {
      _searchMode = false;
      _searchSuspended = false;
    });
    _tabState.value = (index: _currentIndex, searchMode: false);
  }

  /// The overlay's entry finished. Checked against the live state, not the
  /// build that made the callback: a tap that closes search lands before the
  /// frame in which the last tick completes the entry, and must win.
  void _onSearchRevealed() {
    if (!_searchMode || _searchSuspended) return;
    // Material You's overlay is not known to be opaque (see
    // [dropSearchCoverForMaterialYou]); settling hides the tabs anyway.
    if (!context.read<ThemeProvider>().isMaterialYou) {
      _searchCovered.value = true;
    }
    _settleSearch();
  }

  void _settleSearch() {
    final nav = mainNavigatorKey.currentState;
    if (nav == null) return;
    _searchStage.settle(
      nav,
      (_) => ValueListenableBuilder<bool>(
        valueListenable: _searchStage.settled,
        builder: (context, here, _) => here
            ? context.watch<ThemeProvider>().isMaterialYou
                // The field's own back button leaves search as back does, and
                // search fades instead of vanishing with its page.
                ? PopScope(
                    canPop: false,
                    onPopInvokedWithResult: (didPop, _) {
                      if (!didPop) _exitSearch();
                    },
                    child: _m3Search(),
                  )
                : _glassSearch()
            : const SizedBox.shrink(),
      ),
      onRemoved: () {
        if (mounted && _searchMode) _exitSearch();
      },
    );
  }

  Widget _m3Search() => PageStorage(
        key: _searchScreenKey,
        bucket: _searchPlace,
        child: ThemedSearchScreen(onPushDetail: _pushDetailFromSearch),
      );

  Widget _glassSearch() => PageStorage(
        key: _searchScreenKey,
        bucket: _searchPlace,
        child: SearchScreen(
          key: const ValueKey('embedded_search'),
          embedded: true,
          externalController: _searchController,
          externalFocusNode: _searchFocus,
          onPushDetail: _pushDetailFromSearch,
        ),
      );

  void _pushDetailFromSearch(Widget screen) {
    _searchFocus.unfocus();
    // A result tapped before the overlay had landed.
    _settleSearch();
    if (_searchStage.settled.value) {
      mainNavigatorKey.currentState!.push(MaterialPageRoute(builder: (_) => screen));
      return;
    }
    _searchCovered.value = false;
    setState(() {
      _searchSuspended = true;
    });
    final nav = mainNavigatorKey.currentState ?? Navigator.of(context);
    nav.push(MaterialPageRoute(builder: (_) => screen)).then((_) {
      if (mounted) {
        setState(() {
          _searchSuspended = false;
        });
      }
    });
  }

  Widget _searchOverlay(int entry, bool materialYou) => ListenableBuilder(
        key: ValueKey(('search_overlay', entry)),
        listenable: Listenable.merge([_searchStage.settled, _searchEntry]),
        builder: (context, _) {
          if (_searchStage.settled.value || _searchEntry.value != entry) {
            return const SizedBox.shrink();
          }
          return materialYou ? _m3Search() : _glassSearch();
        },
      );

  @override
  Widget build(BuildContext context) {
    // Rebuild ONLY when expansion state flips, not on every playback tick
    // (~1s position updates). Actions still use read.
    final isPanelOpen = context.select<MusicProvider, bool>(
      (p) => p.isPlayerExpanded,
    );
    final mini = MiniPlayerVisibility.instance
      ..follow(context.read<MusicProvider>());
    final hasMiniPlayer = context.select<MusicProvider, bool>(mini.shows);
    final offersNowPlaying =
        context.select<MusicProvider, bool>(mini.offersNowPlaying);

    // If mini player disappeared (queue cleared, track ended, or hidden),
    // ensure the bar expands back if it was minimized.
    if (!hasMiniPlayer && _minimizeController.minimized) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _minimizeController.minimized) {
          _minimizeController.expand();
        }
      });
    }

    final musicProvider = Provider.of<MusicProvider>(context, listen: false);
    final themeProvider = Provider.of<ThemeProvider>(context);

    // The search cover belongs to the glass overlay; Material You's is not known
    // to be opaque, so a cover left over from the glass one must go.
    if (themeProvider.isMaterialYou) {
      dropSearchCoverForMaterialYou(context, _searchCovered);
    }

    // Tab switch requested from a pushed route (Explore tab bar).
    // Consumed post-frame so setState never runs during build.
    final requestedTab =
        context.select<MusicProvider, int?>((p) => p.requestedTab);
    if (requestedTab != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Provider.of<MusicProvider>(context, listen: false)
            .clearRequestedTab();
        _onItemTapped(requestedTab);
      });
    }

    // The bar is search's while search is what one sees; the overlay stays,
    // empty, while search is a page of the navigator.
    final searchShown = _searchMode && !_searchAway;
    final showSearchOverlay = _searchMode && !_searchSuspended;

    return PopScope(
      // Never 	rue: with nothing left to close, back must send the app to the
      // background (see AppPlatform.leaveApp), not finish the activity and throw
      // the Flutter view away. The exit decision is made below, in one place.
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;

        // Back closes the TOPMOST thing. The player has a navigator of its own
        // (lyric provider sheet, options sheets, queue), and only this root
        // handler hears the system back - so it forwards to that navigator
        // before it brings the player down. See [resolveShellBack].
        final playerNav = musicProvider.playerNavigatorKey.currentState;
        // Read live, not from this build: a page pushed since the last build
        // must be what back closes (it used to fall through to "go Home").
        final shellNav = mainNavigatorKey.currentState;
        switch (resolveShellBack(
          isPanelOpen: isPanelOpen,
          playerCanPop: playerNav != null && playerNav.canPop(),
          detailCanPop: shellNav != null && shellNav.canPop(),
          // Material You's search, still coming in, is over every page.
          searchOnTop:
              themeProvider.isMaterialYou && !_searchStage.settled.value
                  ? !_searchSuspended
                  : _searchStage.isOnTop,
          searchMode: _searchMode,
          tabIndex: _currentIndex,
        )) {
          case ShellBackAction.popPlayerRoute:
            playerNav!.pop();
          case ShellBackAction.collapsePlayer:
            musicProvider.setPlayerExpanded(false);
          case ShellBackAction.popDetail:
            // maybePop, not pop: the page decides (selection or reorder mode
            // closes first, exactly like its own back button).
            shellNav?.maybePop();
          case ShellBackAction.exitSearch:
            _exitSearch();
          case ShellBackAction.goHome:
            _onItemTapped(0);
          case ShellBackAction.none:
            unawaited(AppPlatform.leaveApp());
        }
      },
      child: themeProvider.isMaterialYou
          ? _m3Shell(hasMiniPlayer, offersNowPlaying,
              _pages(true, showSearchOverlay))
          : Scaffold(
        extendBody: true,
        backgroundColor: Colors.transparent, // Ambient canvas shines through
        body: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            final music = context.read<MusicProvider>();
            if (mini.shows(music)) {
              _minimizeController.handleNotification(notification);
            }
            return false;
          },
          child: _pages(false, showSearchOverlay),
        ),
        bottomNavigationBar: SafeArea(
          top: false,
          // The nav bar (and the pill it hosts) is painted over the shell's
          // navigator, so a sheet opened from a tab could never cover it.
          child: StepAsideForModals(
          child: _barTap.watch(ThemedNavBar(
                  currentIndex: _currentIndex,
                  onTap: _onTabTapped,
                  searchMode: searchShown,
                  searchLit: _searchMode && _searchAway,
                  minimizeController: hasMiniPlayer ? _minimizeController : null,
                  // Unfolds, and as a tap on the tab: with a page open
                  // over it, only unfolds.
                  onMinimizedTabTap: () {
                    _minimizeController.expand();
                    if (_nothingOverTab) _barTap.run(_backToTop);
                  },
                  onExpandPlayer: () =>
                      Provider.of<MusicProvider>(context, listen: false)
                          .setPlayerExpanded(true),
                  onSearchToggle: (active) {
                    if (active) {
                      _enterSearch();
                    } else {
                      _exitSearch();
                    }
                  },
                  searchController: _searchController,
                  searchFocusNode: _searchFocus,
                  onSearchSubmitted: (query) {
                    _searchFocus.unfocus();
                    if (query.trim().isEmpty) return;
                    final mp = Provider.of<MusicProvider>(context, listen: false);
                    // Honors the visible filter chip instead of forcing tracks.
                    mp.resubmitActiveSearch(query);
                  },
                  onSearchCancel: () {
                    _exitSearch();
                    _onItemTapped(0);
                  },
                  items: const [
                    BottomNavigationBarItem(icon: Icon(Icons.home_rounded), activeIcon: Icon(Icons.home_filled), label: 'Home'),
                    BottomNavigationBarItem(icon: Icon(Icons.explore_outlined), activeIcon: Icon(Icons.explore_rounded), label: 'Explore'),
                    BottomNavigationBarItem(icon: Icon(Icons.library_music_outlined), activeIcon: Icon(Icons.library_music_rounded), label: 'Library'),
                  ],
                )),
          ),
        ),
      ),
    );
  }

  /// The tabs and what opens over them. In Material You the shell below paints
  /// the ground.
  Widget _pages(bool materialYou, bool showSearchOverlay) => Stack(
        children: [
          // z-0: ambient album-art canvas (visible where screens are
          // transparent; opaque screens are migrated in P5).
          if (!materialYou) const AmbientBackdrop(),
          Navigator(
            key: mainNavigatorKey,
            // Sheets and dialogs shown from inside the shell open here,
            // UNDER the nav bar and pill; this lets them step aside.
            observers: [ModalRouteTracker.shell, ShellPageTracker.instance, _searchStage],
            onGenerateRoute: (settings) {
              return MaterialPageRoute(
                settings: settings,
                builder: (_) => ValueListenableBuilder<({int index, bool searchMode})>(
                  valueListenable: _tabState,
                  builder: (context, state, _) {
                    // Under the opaque search overlay once it has landed:
                    // tickers muted, nothing painted, layout untouched.
                    return CoveredGate(
                      covered: _searchCovered,
                      child: (materialYou
                          ? ({required index, required children}) => M3TabStack(
                              index: index,
                              covered: state.searchMode,
                              children: children)
                          : FadeIndexedStack.new)(
                        index: state.index,
                        children: [
                          TickerMode(
                            enabled: state.index == 0,
                            child:
                                _scrolls[0].watch(const ThemedHomeScreen()),
                          ),
                          TickerMode(
                            enabled: state.index == 1 && !state.searchMode,
                            child: _scrolls[1].watch(ThemedExploreScreen(
                              isActive: state.index == 1 && !state.searchMode,
                            )),
                          ),
                          TickerMode(
                            enabled: state.index == 2,
                            child: _scrolls[2].watch(ThemedLibraryScreen(
                              isActive: state.index == 2,
                            )),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              );
            },
          ),
          // Search overlay (in-place transition). The nav bar's search
          // pill morphs into the input; the overlay shows only tabs +
          // results.
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) {
              if (materialYou && child.key != const ValueKey('search_gone')) {
                return SearchRevealProbe(
                  animation: animation,
                  onRevealed: _onSearchRevealed,
                  child: M3OverTabs(
                    animation: animation,
                    leavesForTabs: () => !_searchMode,
                    child: child,
                  ),
                );
              }
              final transition = FadeTransition(
                opacity: animation,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(0, 0.03),
                    end: Offset.zero,
                  ).animate(animation),
                  child: child,
                ),
              );
              if (child.key == const ValueKey('search_gone')) {
                return transition;
              }
              return SearchRevealProbe(
                animation: animation,
                onRevealed: _onSearchRevealed,
                child: transition,
              );
            },
            child: showSearchOverlay
                ? _searchOverlay(_searchEntry.value, materialYou)
                : const SizedBox.shrink(key: ValueKey('search_gone')),
          ),
          // Content fades into black under the nav bar and pill, which are
          // drawn over it (and refract what is left). Below a sheet, it
          // steps aside with them.
          if (!materialYou)
            const Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: StepAsideForModals(child: BottomEdgeScrim()),
            ),
        ],
      );

  Widget _m3Shell(bool hasMiniPlayer, bool offersNowPlaying, Widget pages) =>
      M3BottomStack(
        resetOn: (_currentIndex, _searchMode, _retaps),
        mini: hasMiniPlayer
            ? const StepAsideForModals(
                child: M3MiniOverBar(child: M3MiniBar()))
            : null,
        nav: M3ClearForDiscover(
          child: StepAsideForModals(
            child: M3NavBar(
              selectedIndex: _currentIndex,
              onSelected: _onTabTapped,
              onSearch: _enterSearch,
              searching: _searchMode,
              nowPlaying: offersNowPlaying ? const M3NowPlayingButton() : null,
              destinations: const [
                M3NavDestination(
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  label: 'Home',
                ),
                M3NavDestination(
                  icon: Icons.explore_outlined,
                  selectedIcon: Icons.explore_rounded,
                  label: 'Explore',
                ),
                M3NavDestination(
                  icon: Icons.library_music_outlined,
                  selectedIcon: Icons.library_music_rounded,
                  label: 'Library',
                ),
              ],
            ),
          ),
        ),
        body: pages,
      );
}
