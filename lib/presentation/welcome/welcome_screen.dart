// The first run: five pages, one ribbon.
//
// The page position drives everything, so the picture follows the finger. Time
// only runs while something is happening: the logo drawing itself, a
// demonstration, a touched ribbon, and a slow breath that stops when nobody has
// touched the page for a while. Reduced motion shows still pictures.

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../design/motion/ambient_loop.dart';
import '../../design/tokens/motion.dart';
import '../../m3/components/m3_buttons.dart';
import '../../m3/components/m3_connected_group.dart';
import '../../m3/pages/more/m3_sign_in_page.dart';
import '../../models/lyrics_entry.dart';
import '../../providers/accent_controller.dart';
import '../../providers/theme_provider.dart';
import '../../screens/login_screen.dart';
import '../../services/auth_service.dart';
import '../../services/lyrics/lyric_clock.dart';
import '../../widgets/jelly_press.dart';
import '../../widgets/lyric_line/lyric_line.dart';
import 'welcome_gate.dart' show WelcomeBack;
import 'welcome_look.dart';
import 'welcome_phones.dart';
import 'welcome_stage.dart';

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({
    super.key,
    required this.initialPage,
    required this.onPage,
    required this.onDone,
    required this.onRevealApp,
    this.fromLaunch = false,
  });

  /// The launch screen was just there, with the logo on it.
  final bool fromLaunch;

  final int initialPage;
  final ValueChanged<int> onPage;
  final Future<void> Function({required bool skipped}) onDone;
  final VoidCallback onRevealApp;

  @override
  State<WelcomeScreen> createState() => WelcomeScreenState();
}

class WelcomeScreenState extends State<WelcomeScreen> {
  final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();
  bool Function()? _pageBack;

  /// True if the welcome went back a step; false on its first page.
  bool back() {
    final nav = _navigator.currentState;
    if (nav != null && nav.canPop()) {
      unawaited(nav.maybePop());
      return true;
    }
    return _pageBack?.call() ?? false;
  }

  // The app's own navigator may not exist yet; signing in needs one.
  @override
  Widget build(BuildContext context) => WelcomeBack(
        onBack: back,
        child: NotificationListener<NavigationNotification>(
          // Back is the welcome's for as long as it is here (WelcomeGate).
          onNotification: (_) => true,
          child: HeroControllerScope.none(
            child: Navigator(
              key: _navigator,
              onGenerateRoute: (_) => PageRouteBuilder<void>(
                opaque: false,
                pageBuilder: (_, __, ___) => _Welcome(widget, this),
              ),
            ),
          ),
        ),
      );
}

/// A clock for the sample lines that says what the demonstration says.
class _SampleClock extends LyricClock {
  int _ms = 0;

  @override
  int get positionMs => _ms;

  void show(int ms) {
    if (ms == _ms) return;
    _ms = ms;
    notifyListeners();
  }
}

class _Welcome extends StatefulWidget {
  const _Welcome(this.host, this.shell);
  final WelcomeScreen host;
  final WelcomeScreenState shell;

  @override
  State<_Welcome> createState() => _WelcomeState();
}

class _WelcomeState extends State<_Welcome>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final PageController _pages =
      PageController(initialPage: widget.host.initialPage);
  late final ValueNotifier<double> _at =
      ValueNotifier(widget.host.initialPage.toDouble());
  late int _page = widget.host.initialPage;

  late final AnimationController _draw =
      AnimationController(vsync: this, duration: Motion.welcomeDraw);
  late final AnimationController _sweep =
      AnimationController(vsync: this, duration: Motion.welcomeMix);
  late final AnimationController _song =
      AnimationController(vsync: this, duration: Motion.welcomeSong);
  late final AnimationController _pluck =
      AnimationController(vsync: this, duration: Motion.welcomePluck);
  late final AnimationController _spread = AnimationController(
      vsync: this, duration: Motion.welcomeLand, value: 1);
  late final AnimationController _land =
      AnimationController(vsync: this, duration: Motion.welcomeLand);
  final AmbientLoop _breath = AmbientLoop(period: Motion.welcomeBreath);
  final ValueNotifier<double> _mix = ValueNotifier(0);
  final RibbonTouch _touch = RibbonTouch();
  final _SampleClock _clock = _SampleClock();

  Timer? _asleep;
  bool? _still;
  bool _shown = true;
  bool _inStep = false;
  bool _leaving = false;
  bool _translated = false;
  Offset _spreadFrom = Offset.zero;
  WelcomeLook? _look;
  WelcomeLook? _was;
  WelcomeMotion? _motion;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.shell._pageBack = _back;
    _pages.addListener(() {
      _at.value = _pages.page ?? _at.value;
      _stir();
    });
    _sweep.addListener(() => _setMix(_sweepAt(_sweep.value)));
    _song.addListener(() =>
        _clock.show((_song.value * Motion.welcomeSong.inMilliseconds).round()));
  }

  /// There and a little back: the demonstration rests with both songs on.
  static double _sweepAt(double t) {
    double ease(double x) => x * x * (3 - 2 * x);
    return t < .68 ? ease(t / .68) : 1 - .5 * ease((t - .68) / .32);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _shown = TickerMode.valuesOf(context).enabled;
    final still = MediaQuery.disableAnimationsOf(context);
    if (still != _still) {
      _still = still;
      _motion = WelcomeMotion(
        page: _at,
        draw: CurvedAnimation(parent: _draw, curve: Motion.drain),
        breath: _breath,
        mix: _mix,
        song: _song,
        pluck: _pluck,
        land: _land,
        still: still,
        arriving: widget.host.fromLaunch && widget.host.initialPage == 0,
      );
      if (still || _page > 0) {
        _draw.value = 1;
        _breath.active = false;
      } else if (_draw.value == 0) {
        unawaited(_draw.forward());
      }
      _demonstrate();
    }
    _stir();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _stir();
    } else {
      _breath.active = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.shell._pageBack = null;
    _asleep?.cancel();
    _breath.dispose();
    for (final c in [_draw, _sweep, _song, _pluck, _spread, _land]) {
      c.dispose();
    }
    _pages.dispose();
    _at.dispose();
    _mix.dispose();
    _touch.dispose();
    _clock.dispose();
    super.dispose();
  }

  /// Somebody is here: keep the ribbon breathing for a while.
  void _stir() {
    _asleep?.cancel();
    if (_still ?? true) return;
    _breath.active = _shown;
    _asleep = Timer(Motion.welcomeAwake, () => _breath.active = false);
  }

  void _setMix(double v) {
    _mix.value = v;
    final inStep = beatLock(v) > .96;
    if (inStep && !_inStep && !_sweep.isAnimating) {
      unawaited(HapticFeedback.mediumImpact());
    }
    _inStep = inStep;
  }

  /// Plays what the page has to show, once it is the page.
  void _demonstrate() {
    _sweep.stop();
    _song.stop();
    final still = _still ?? false;
    if (_page == WelcomePage.mix) {
      if (still) {
        _setMix(.5);
      } else {
        unawaited(_sweep.forward(from: 0));
      }
    } else if (_page == WelcomePage.lyrics) {
      if (still) {
        _song.value = .5;
      } else {
        unawaited(_song.forward(from: 0));
      }
    } else if (_page == WelcomePage.look) {
      // The wallpaper colours, for the phone that would wear them.
      unawaited(context.read<ThemeProvider>().refreshSystemPalette());
    }
  }

  void _onPage(int page) {
    setState(() => _page = page);
    widget.host.onPage(page);
    unawaited(HapticFeedback.selectionClick());
    _demonstrate();
  }

  void _go(int page) {
    if (_still ?? false) {
      _pages.jumpToPage(page);
    } else {
      unawaited(_pages.animateToPage(page,
          duration: Motion.ambient, curve: Motion.pageCurve));
    }
  }

  bool _back() {
    if (_leaving) return true;
    if (_page == 0) return false;
    _go(_page - 1);
    return true;
  }

  void _next() {
    if (_page < WelcomePage.count - 1) {
      _go(_page + 1);
    } else {
      unawaited(_leave(skipped: false));
    }
  }

  Future<void> _leave({required bool skipped}) async {
    if (_leaving) return;
    setState(() => _leaving = true);
    _sweep.stop();
    _song.stop();
    unawaited(HapticFeedback.mediumImpact());
    widget.host.onRevealApp();
    if (!(_still ?? false)) {
      await _appDrawn();
      if (!mounted) return;
      await _land.forward().orCancel.catchError((Object _) {});
    }
    await widget.host.onDone(skipped: skipped);
  }

  /// The app's first frames are its slowest, and would swallow the landing: wait
  /// until frames come on time again.
  Future<void> _appDrawn() async {
    final binding = WidgetsBinding.instance;
    final since = Stopwatch()..start();
    await binding.endOfFrame;
    for (var calm = 0; calm < 3 && since.elapsed < Motion.welcomeLand;) {
      final frame = Stopwatch()..start();
      await binding.endOfFrame;
      calm = frame.elapsed < Motion.lateFrame ? calm + 1 : 0;
    }
  }

  void _pick(AppThemeMode mode, Offset from) {
    final themes = context.read<ThemeProvider>();
    if (themes.currentTheme == mode) return;
    unawaited(HapticFeedback.mediumImpact());
    _spreadLook(from);
    unawaited(themes.switchTheme(mode));
  }

  /// The next look spreads over this one from where it was chosen.
  void _spreadLook(Offset from) {
    _was = _look;
    _spreadFrom = from;
    if (!(_still ?? false)) unawaited(_spread.forward(from: 0));
  }

  // ── Touch ────────────────────────────────────────────────────────────────

  void _down(PointerDownEvent e) {
    _stir();
    if (_still ?? true) return;
    final i = WelcomeStage.pointAt(e.localPosition);
    if (i < 0) return;
    _pluck.stop();
    _touch.grab(i, e.localPosition);
  }

  void _move(PointerMoveEvent e) {
    if (_touch.held) _touch.drag(e.localPosition);
  }

  void _up(PointerEvent e) {
    if (!_touch.held) return;
    final pulled = _touch.pull.distance > 14;
    _touch.letGo();
    unawaited(_pluck.forward(from: 0));
    if (pulled) unawaited(HapticFeedback.lightImpact());
  }

  // ── Build ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final themes = context.watch<ThemeProvider>();
    final look = WelcomeLook.of(
      context,
      materialYou: themes.isMaterialYou,
      black: themes.isMaterialYou ? themes.m3Black : themes.isAmoled,
    );
    _look = look;
    final media = MediaQuery.of(context);
    final size = media.size;
    final scale = media.textScaler.scale(16) / 16;
    const bar = 56.0;
    final foot = 88.0 + math.max(media.viewPadding.bottom, 8);
    final room = size.height - media.viewPadding.top - bar - foot;
    // Large words need the room more than the picture does, and no page hides
    // what can be touched: the picture gives way to what the page has to say.
    final cramped = scale > 1.25 || size.height < 640;
    final stages = [
      for (final (share, words) in const [
        (.60, 170.0),
        (.56, 292.0),
        (.58, 250.0),
        (.60, 214.0),
        (.55, 314.0),
      ])
        Rect.fromLTWH(
          0,
          media.viewPadding.top + bar,
          size.width,
          math
              .min(room * (cramped ? .44 : share), room - words * scale)
              .clamp(math.min(190.0, room * (cramped ? .38 : .44)), 600.0),
        ),
    ];
    final under = media.viewPadding.bottom;
    final navBar = look.materialYou
        ? Rect.fromLTWH(
            0, size.height - under - 64, size.width, 64 + under)
        : Rect.fromLTWH(
            16, size.height - under - 9 - 62, size.width - 32, 62);
    final motion = _motion!;

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: Material(
        type: MaterialType.transparency,
        child: DefaultTextStyle(
          style: look.body,
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: CustomPaint(
                  painter: WelcomeGround(
                    look: look,
                    was: _was ?? look,
                    spread:
                        CurvedAnimation(parent: _spread, curve: Motion.standard),
                    origin: _spreadFrom,
                    page: _at,
                    land: CurvedAnimation(parent: _land, curve: Motion.drain),
                  ),
                ),
              ),
              ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: WelcomeStage(
                      motion: motion,
                      touch: _touch,
                      look: look,
                      stages: stages,
                      navBar: navBar,
                      screen: size,
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                ignoring: _leaving,
                child: _Leaving(
                  land: _land,
                  come: motion.arriving ? _draw : null,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PageView(
                        controller: _pages,
                        onPageChanged: _onPage,
                        children: [
                          for (var i = 0; i < WelcomePage.count; i++)
                            _PageFrame(
                              index: i,
                              at: _at,
                              still: motion.still,
                              stage: stages[i],
                              foot: foot,
                              picture: _picture(i, look, stages[i], themes),
                              title: _title(i),
                              text: _text(i),
                              look: look,
                              cramped: cramped,
                              below: _below(i, look, themes),
                            ),
                        ],
                      ),
                      Positioned(
                        left: 24,
                        right: 12,
                        top: media.viewPadding.top,
                        height: bar,
                        child: _TopBar(
                          at: _at,
                          page: _page,
                          look: look,
                          onSkip: () => _leave(skipped: true),
                        ),
                      ),
                      Positioned(
                        left: 24,
                        right: 24,
                        bottom: math.max(media.viewPadding.bottom, 8) + 16,
                        height: 56,
                        child: _BigButton(
                          look: look,
                          label: switch (_page) {
                            WelcomePage.hello => 'Show me around',
                            WelcomePage.ready => 'Start listening',
                            _ => 'Next',
                          },
                          onTap: _next,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _title(int page) => switch (page) {
        WelcomePage.hello => 'Mine Music',
        WelcomePage.mix => 'Every song flows into the next',
        WelcomePage.lyrics => 'Lyrics that move with the voice',
        WelcomePage.look => 'Two looks. Pick yours',
        _ => 'Ready when you are',
      };

  String _text(int page) => switch (page) {
        WelcomePage.hello =>
          'Your music, shaped by you. Go on, pluck the ribbon.',
        WelcomePage.mix =>
          'AutoMix brings both songs into step. Drag to blend them yourself.',
        WelcomePage.lyrics =>
          'Word by word, in time with the singer. Tap a line to sing it again.',
        WelcomePage.look => 'You can change it any time in Settings.',
        _ => 'No account needed. Sign in now, later or never.',
      };

  Widget? _picture(int page, WelcomeLook look, Rect stage, ThemeProvider themes) =>
      switch (page) {
        WelcomePage.lyrics => _SungLines(
            look: look,
            clock: _clock,
            song: _song,
            translated: _translated,
            onLine: (i) {
              _song.value = _lineStarts[i] / Motion.welcomeSong.inMilliseconds;
              unawaited(HapticFeedback.selectionClick());
              if (!(_still ?? false)) unawaited(_song.forward());
            },
          ),
        WelcomePage.look => _Phones(
            stage: stage,
            look: look,
            themes: themes,
            still: _still ?? false,
            onPick: _pick,
          ),
        _ => null,
      };

  Widget? _below(int page, WelcomeLook look, ThemeProvider themes) =>
      switch (page) {
        WelcomePage.mix => _Crossfader(
            look: look,
            mix: _mix,
            onChanged: (v) {
              _sweep.stop();
              _setMix(v);
            },
          ),
        WelcomePage.lyrics => Align(
            alignment: AlignmentDirectional.centerStart,
            child: _Chip(
              look: look,
              label: _translated ? 'Hide translation' : 'Show translation',
              icon: Icons.translate_rounded,
              on: _translated,
              onTap: () => setState(() => _translated = !_translated),
            ),
          ),
        WelcomePage.look =>
          _Shades(look: look, themes: themes, before: _spreadLook),
        WelcomePage.ready => _ReadyRows(look: look),
        _ => null,
      };
}

/// The words leave as the welcome does.
/// The words are gone before the bar comes down through them.
class _Leaving extends StatelessWidget {
  const _Leaving({required this.land, required this.child, this.come});
  final Animation<double> land;

  /// The logo coming from the launch screen: the words follow it.
  final Animation<double>? come;
  final Widget child;

  @override
  Widget build(BuildContext context) => FadeTransition(
        opacity: ReverseAnimation(
            CurvedAnimation(parent: land, curve: const Interval(0, .10))),
        child: come == null
            ? child
            : FadeTransition(
                opacity: CurvedAnimation(
                    parent: come!, curve: const Interval(.28, .62)),
                child: child,
              ),
      );
}

/// One page: room for the picture, then the words, then what can be touched.
class _PageFrame extends StatelessWidget {
  const _PageFrame({
    required this.index,
    required this.at,
    required this.still,
    required this.stage,
    required this.foot,
    required this.picture,
    required this.title,
    required this.text,
    required this.look,
    required this.cramped,
    required this.below,
  });

  /// Little room for large words: smaller headlines, closer together.
  final bool cramped;
  final int index;
  final ValueListenable<double> at;
  final bool still;
  final Rect stage;
  final double foot;
  final Widget? picture;
  final String title, text;
  final WelcomeLook look;
  final Widget? below;

  /// Words come in one after another, a little further than the page.
  Widget _late(double step, Widget child) => AnimatedBuilder(
        animation: at,
        builder: (context, child) {
          final d = index - at.value;
          final a = (1 - d.abs() * 1.6).clamp(0.0, 1.0);
          return Transform.translate(
            offset: still ? Offset.zero : Offset(d * step, 0),
            child: Opacity(opacity: a, child: child),
          );
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Padding(
        padding: EdgeInsets.only(bottom: foot),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: stage.top),
            SizedBox(
              height: stage.height,
              child: picture == null ? null : _late(0, picture!),
            ),
            Expanded(
              child: _SoftFoot(
                child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(24, cramped ? 10 : 20, 24, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _late(
                      60,
                      Semantics(
                        header: true,
                        // Already the largest words here: they grow less.
                        child: Text(title,
                            textScaler: MediaQuery.textScalerOf(context)
                                .clamp(maxScaleFactor: cramped ? 1 : 1.2),
                            style: index == WelcomePage.hello
                                ? look.title.copyWith(
                                    fontSize: look.title.fontSize! * 1.32)
                                : cramped
                                    ? look.title.copyWith(fontSize: 24)
                                    : look.title),
                      ),
                    ),
                    SizedBox(height: cramped ? 6 : 10),
                    _late(120, Text(text, style: look.body)),
                    if (below != null) ...[
                      SizedBox(height: cramped ? 10 : 20),
                      _late(180, below!),
                    ],
                  ],
                ),
              )),
            ),
          ],
        ),
      ),
    );
  }
}

/// Words that do not fit fade out above the button, which says there is more.
/// Costs nothing when everything fits.
class _SoftFoot extends StatefulWidget {
  const _SoftFoot({required this.child});
  final Widget child;

  @override
  State<_SoftFoot> createState() => _SoftFootState();
}

class _SoftFootState extends State<_SoftFoot> {
  bool _more = false;

  bool _see(ScrollMetrics m) {
    final more = m.extentAfter > 4;
    if (more != _more) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _more = more);
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollMetricsNotification>(
        onNotification: (n) => _see(n.metrics),
        child: NotificationListener<ScrollUpdateNotification>(
          onNotification: (n) => _see(n.metrics),
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (r) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                const Color(0xFFFFFFFF),
                const Color(0xFFFFFFFF),
                _more ? const Color(0x00FFFFFF) : const Color(0xFFFFFFFF),
              ],
              stops: [0, 1 - (28 / math.max(r.height, 56)), 1],
            ).createShader(r),
            child: widget.child,
          ),
        ),
      );
}

/// Where you are, and the way out.
class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.at,
    required this.page,
    required this.look,
    required this.onSkip,
  });

  final ValueListenable<double> at;
  final int page;
  final WelcomeLook look;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Semantics(
            label: 'Page ${page + 1} of ${WelcomePage.count}',
            child: CustomPaint(
              size: const Size(96, 8),
              painter: _Dots(at, look.ink),
            ),
          ),
          const Spacer(),
          // Nothing to skip on the last page; the room stays.
          Visibility.maintain(
            visible: page < WelcomePage.count - 1,
            child: JellyPress(
              onTap: onSkip,
              semanticLabel: 'Skip the introduction',
              child: ExcludeSemantics(
                child: ConstrainedBox(
                  constraints:
                      const BoxConstraints(minWidth: 64, minHeight: 48),
                  child: Center(
                    widthFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text('Skip',
                          style: look.label.copyWith(color: look.soft)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
}

class _Dots extends CustomPainter {
  _Dots(this.at, this.ink) : super(repaint: at);
  final ValueListenable<double> at;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    var x = 0.0;
    for (var i = 0; i < WelcomePage.count; i++) {
      final on = (1 - (at.value - i).abs()).clamp(0.0, 1.0);
      final w = 8 + 20 * on;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 0, w, 8), const Radius.circular(4)),
        Paint()..color = ink.withValues(alpha: .46 + .54 * on),
      );
      x += w + 7;
    }
  }

  @override
  bool shouldRepaint(_Dots old) => old.ink != ink;
}

class _BigButton extends StatelessWidget {
  const _BigButton(
      {required this.look, required this.label, required this.onTap});
  final WelcomeLook look;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (look.materialYou) {
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SizedBox(
            width: double.infinity,
            child: M3Button(
                label: label, size: M3ButtonSize.medium, onPressed: onTap),
          ),
        ),
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: JellyPress(
          onTap: onTap,
          borderRadius: 28,
          semanticLabel: label,
          child: ExcludeSemantics(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFFFFFFFF), Color(0xFFD9E3F5)],
                ),
              ),
              child: SizedBox(
                height: 56,
                width: double.infinity,
                child: Center(
                  child: AnimatedSwitcher(
                    duration: Motion.resolve(context, Motion.normal),
                    child: Text(label,
                        key: ValueKey(label),
                        style: look.label
                            .copyWith(color: look.onAccent, fontSize: 16)),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ── AutoMix ────────────────────────────────────────────────────────────────

class _Crossfader extends StatelessWidget {
  const _Crossfader(
      {required this.look, required this.mix, required this.onChanged});
  final WelcomeLook look;
  final ValueNotifier<double> mix;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) {
          void at(Offset p) =>
              onChanged(((p.dx - 24) / (box.maxWidth - 48)).clamp(0.0, 1.0));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ValueListenableBuilder<double>(
                valueListenable: mix,
                builder: (context, v, child) => Semantics(
                  slider: true,
                  label: 'Crossfader between two songs',
                  value: '${(v * 100).round()} percent',
                  increasedValue:
                      '${(math.min(1, v + .1) * 100).round()} percent',
                  decreasedValue:
                      '${(math.max(0, v - .1) * 100).round()} percent',
                  onIncrease: () => onChanged(math.min(1, v + .1)),
                  onDecrease: () => onChanged(math.max(0, v - .1)),
                  child: child,
                ),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (d) => at(d.localPosition),
                  onHorizontalDragUpdate: (d) => at(d.localPosition),
                  onTapUp: (d) => at(d.localPosition),
                  child: CustomPaint(
                    size: const Size(double.infinity, 52),
                    painter: _Fader(mix, look),
                  ),
                ),
              ),
              const SizedBox(height: 4),
              ExcludeSemantics(
                child: ValueListenableBuilder<double>(
                  valueListenable: mix,
                  builder: (context, v, _) {
                    final bpm =
                        (124 - 12 * beatLock(v)).round().clamp(112, 124);
                    final small = look.body.copyWith(fontSize: 13);
                    return Row(
                      children: [
                        Expanded(child: Text('Slow Tide\n112 BPM', style: small)),
                        Expanded(
                          child: Text('Northbound\n$bpm BPM',
                              textAlign: TextAlign.end, style: small),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          );
        },
      );
}

class _Fader extends CustomPainter {
  _Fader(this.mix, this.look) : super(repaint: mix);
  final ValueListenable<double> mix;
  final WelcomeLook look;

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final thick = look.materialYou ? 16.0 : 8.0;
    final x = 24 + (size.width - 48) * mix.value;
    final gap = look.materialYou ? 8.0 : 0.0;
    // One song at each end, both in between.
    final paint = Paint()
      ..shader = LinearGradient(colors: [look.songA.body, look.songB.body])
          .createShader(Rect.fromLTWH(24, 0, size.width - 48, size.height));
    void part(double from, double to) {
      if (to - from < 2) return;
      canvas.drawRRect(
          RRect.fromLTRBR(from, y - thick / 2, to, y + thick / 2,
              Radius.circular(thick / 2)),
          paint);
    }

    part(4, x - gap);
    part(x + gap, size.width - 4);
    if (look.materialYou) {
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset(x, y), width: 5, height: 44),
              const Radius.circular(2.5)),
          Paint()..color = look.accent);
    } else {
      final thumb = Offset(x, y);
      canvas.drawCircle(
          thumb + const Offset(0, 3),
          18,
          Paint()
            ..color = const Color(0x66000000)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6));
      canvas.drawCircle(thumb, 18, Paint()..color = const Color(0xFFF4F7FF));
      final lock = beatLock(mix.value);
      canvas.drawCircle(
          thumb,
          5 + 3 * lock,
          Paint()
            ..color = Color.lerp(
                look.songA.body, look.songB.body, mix.value)!);
    }
  }

  @override
  bool shouldRepaint(_Fader old) => old.look != look;
}

// ── Lyrics ─────────────────────────────────────────────────────────────────

const List<int> _lineStarts = [300, 2700, 5100];

/// Three lines written for this page, sung at a human pace.
final List<LyricsEntry> _lines = [
  _sung(300, 'Every light in the city', [380, 420, 180, 170, 900]),
  _sung(2700, 'is singing back to me', [260, 620, 420, 200, 620]),
  _sung(5100, 'and I know every word', [240, 260, 420, 480, 820]),
];

const List<String> _meanings = [
  'Cada luz de la ciudad',
  'me canta de vuelta',
  'y me sé cada palabra',
];

LyricsEntry _sung(int from, String text, List<int> lengths) {
  var at = from;
  final words = <WordTiming>[];
  for (final (i, w) in text.split(' ').indexed) {
    words.add(WordTiming(timeMs: at, durationMs: lengths[i], text: w));
    at += lengths[i];
  }
  return LyricsEntry(timeMs: from, endMs: at, text: text, words: words);
}

class _SungLines extends StatelessWidget {
  const _SungLines({
    required this.look,
    required this.clock,
    required this.song,
    required this.translated,
    required this.onLine,
  });

  final WelcomeLook look;
  final LyricClock clock;
  final Animation<double> song;
  final bool translated;
  final ValueChanged<int> onLine;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
        child: LayoutBuilder(
          builder: (context, box) => FittedBox(
            fit: BoxFit.scaleDown,
            alignment: AlignmentDirectional.centerStart,
            child: SizedBox(
              width: box.maxWidth,
              child: Padding(
                padding: EdgeInsets.only(
                    bottom:
                        box.maxHeight * (box.maxHeight < 200 ? .36 : .27)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < _lines.length; i++)
                      _line(context, i),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

  Widget _line(BuildContext context, int i) {
    final entry = _lines[i];
    final reduced = MediaQuery.disableAnimationsOf(context);
    final light = look.ground.computeLuminance() > .5;
    return Semantics(
      button: true,
      label: entry.text,
      hint: 'Sing this line again',
      child: ExcludeSemantics(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onLine(i),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColorFiltered(
                  colorFilter: ColorFilter.mode(look.ink, BlendMode.srcIn),
                  child: LyricLine(
                    entry: entry,
                    clock: clock,
                    feather: true,
                    glow: !reduced,
                    tailAlpha: light ? .56 : .46,
                    style: look.title.copyWith(fontSize: 30, height: 1.2),
                  ),
                ),
                AnimatedSize(
                  duration: Motion.resolve(context, Motion.emphasized),
                  curve: Motion.standard,
                  alignment: Alignment.topLeft,
                  child: translated
                      ? Padding(
                          padding: const EdgeInsets.only(top: 3),
                          child: Text(_meanings[i],
                              style: look.body.copyWith(fontSize: 16)),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({
    required this.look,
    required this.label,
    required this.icon,
    required this.on,
    required this.onTap,
  });

  final WelcomeLook look;
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ink = on ? look.onAccent : look.ink;
    return Semantics(
      button: true,
      toggled: on,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: JellyPress(
        onTap: onTap,
        borderRadius: 24,
        child: AnimatedContainer(
          duration: Motion.resolve(context, Motion.normal),
          curve: Motion.standard,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          decoration: BoxDecoration(
            color: on ? look.accent : look.panel,
            borderRadius:
                BorderRadius.circular(look.materialYou && on ? 16 : 24),
            border: Border.all(color: look.edge),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 20, color: ink),
              const SizedBox(width: 8),
              Flexible(
                  child: Text(label, style: look.label.copyWith(color: ink))),
            ],
          ),
        ),
      ),
    );
  }
}

// ── The two looks ──────────────────────────────────────────────────────────

class _Phones extends StatelessWidget {
  const _Phones({
    required this.stage,
    required this.look,
    required this.themes,
    required this.still,
    required this.onPick,
  });

  final Rect stage;
  final WelcomeLook look;
  final ThemeProvider themes;
  final bool still;
  final void Function(AppThemeMode mode, Offset from) onPick;

  @override
  Widget build(BuildContext context) {
    final material = themes.isMaterialYou;
    final scheme = themes.m3Scheme(
      platform: MediaQuery.platformBrightnessOf(context),
      accent: context.watch<AccentController>().accent,
    );
    final words =
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.15);
    final names = words.scale(20) + 20;
    final tall = math.min(stage.height - names,
        (stage.width * .5 - 20) * kPhoneSize.height / kPhoneSize.width);
    final wide = tall * kPhoneSize.width / kPhoneSize.height;
    // Close together, but each name keeps its own half.
    final apart = math.max(
        math.min(stage.width * .235, wide * .56 + 14), stage.width * .225);

    Widget phone(AppThemeMode mode, String name, int side, bool on) {
      final at = Offset(
          stage.width / 2 + side * apart, (stage.height - names) / 2);
      return Positioned(
        left: at.dx - wide / 2,
        top: 0,
        width: wide,
        height: stage.height,
        child: Semantics(
          button: true,
          selected: on,
          inMutuallyExclusiveGroup: true,
          label: name,
          excludeSemantics: true,
          onTap: () => onPick(mode, stage.topLeft + at),
          child: JellyPress(
            haptic: JellyHaptic.none,
            onTap: () => onPick(mode, stage.topLeft + at),
            child: Column(
              children: [
                SizedBox(
                  height: stage.height - names,
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: on ? 1 : 0),
                    duration: Motion.resolve(context, Motion.emphasized),
                    curve:
                        look.materialYou ? Motion.springCurve : Motion.standard,
                    builder: (context, t, child) => Transform(
                      // Both stand on the same line.
                      alignment: Alignment.bottomCenter,
                      transform: Matrix4.identity()
                        ..rotateZ(side * .05 * (1 - t))
                        ..scaleByDouble(
                            .84 + .14 * t, .84 + .14 * t, 1, 1),
                      child: child,
                    ),
                    child: Center(
                      child: SizedBox(
                        width: wide,
                        height: tall,
                        child: WelcomePhone(
                          scheme: scheme,
                          materialYou: mode == AppThemeMode.materialYou,
                          black: mode == AppThemeMode.materialYou
                              ? themes.m3Black
                              : themes.isAmoled,
                        ),
                      ),
                    ),
                  ),
                ),
                SizedBox(
                  height: names,
                  child: OverflowBox(
                    maxWidth: stage.width * .45 - 4,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          on
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          size: 20,
                          color: on ? look.accent : look.soft,
                        ),
                        const SizedBox(width: 7),
                        Flexible(
                          child: Text(
                            name,
                            textScaler: words,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: look.label
                                .copyWith(color: on ? look.ink : look.soft),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final glass = phone(AppThemeMode.glassmorphism, 'Liquid Glass', -1, !material);
    final you = phone(AppThemeMode.materialYou, 'Material You', 1, material);
    return Stack(
      clipBehavior: Clip.none,
      children: material ? [glass, you] : [you, glass],
    );
  }
}

/// Light and dark for the chosen look.
class _Shades extends StatelessWidget {
  const _Shades(
      {required this.look, required this.themes, required this.before});
  final WelcomeLook look;
  final ThemeProvider themes;
  final ValueChanged<Offset> before;

  @override
  Widget build(BuildContext context) {
    final from = MediaQuery.sizeOf(context).bottomCenter(Offset.zero);
    final narrow = MediaQuery.sizeOf(context).width < 440;
    if (themes.isMaterialYou) {
      return M3ConnectedGroup<M3Appearance>(
        height: 48,
        // Names rather than signs where there is no room for both.
        segments: [
          M3Segment(
              value: M3Appearance.system,
              label: 'Auto',
              icon: narrow ? null : Icons.brightness_auto_rounded),
          M3Segment(
              value: M3Appearance.light,
              label: 'Light',
              icon: narrow ? null : Icons.light_mode_rounded),
          M3Segment(
              value: M3Appearance.dark,
              label: 'Dark',
              icon: narrow ? null : Icons.dark_mode_rounded),
          M3Segment(
              value: M3Appearance.black,
              label: 'Black',
              icon: narrow ? null : Icons.contrast_rounded),
        ],
        selected: {themes.m3Appearance},
        onChanged: (v) {
          before(from);
          unawaited(themes.setM3Appearance(v.first));
        },
      );
    }
    return Wrap(
      spacing: 10,
      runSpacing: 10,
      children: [
        _Chip(
          look: look,
          label: 'Cover colours',
          icon: Icons.blur_on_rounded,
          on: !themes.isAmoled,
          onTap: () {
            if (!themes.isAmoled) return;
            before(from);
            unawaited(themes.setAmoled(false));
          },
        ),
        _Chip(
          look: look,
          label: 'Pure black',
          icon: Icons.contrast_rounded,
          on: themes.isAmoled,
          onTap: () {
            if (themes.isAmoled) return;
            before(from);
            unawaited(themes.setAmoled(true));
          },
        ),
      ],
    );
  }
}

// ── Ready ──────────────────────────────────────────────────────────────────

class _ReadyRows extends StatelessWidget {
  const _ReadyRows({required this.look});
  final WelcomeLook look;

  @override
  Widget build(BuildContext context) {
    final signedIn =
        context.select<AuthService, bool>((auth) => auth.isLoggedIn);
    return Column(
      children: [
        _row(
          icon: signedIn
              ? Icons.check_circle_rounded
              : Icons.account_circle_rounded,
          title: signedIn ? 'You are signed in' : 'Sign in with Google',
          text: signedIn
              ? 'Your playlists and likes are on their way.'
              : 'Brings your YouTube Music playlists and likes.',
          onTap: signedIn
              ? null
              // Here, and not above the app's shell, which may not be there.
              : () => unawaited(Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => look.materialYou
                          ? const M3SignInPage()
                          : LoginScreen(),
                    ),
                  )),
        ),
        const SizedBox(height: 16),
        MergeSemantics(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(width: 18),
              Icon(Icons.system_update_rounded, size: 20, color: look.soft),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  'New versions come to you. The app says when one is ready '
                  'and fetches it when you agree.',
                  style: look.body.copyWith(fontSize: 13.5, height: 1.4),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _row({
    required IconData icon,
    required String title,
    required String text,
    VoidCallback? onTap,
  }) {
    final card = DecoratedBox(
      decoration: BoxDecoration(
        color: look.panel,
        borderRadius: BorderRadius.circular(look.materialYou ? 24 : 20),
        border: Border.all(color: look.edge),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
        child: Row(
          children: [
            Icon(icon, color: look.accent, size: 26),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: look.label),
                  const SizedBox(height: 2),
                  Text(text, style: look.body.copyWith(fontSize: 13.5, height: 1.35)),
                ],
              ),
            ),
            if (onTap != null)
              Icon(Icons.chevron_right_rounded, color: look.soft),
          ],
        ),
      ),
    );
    return onTap == null
        ? MergeSemantics(child: card)
        : Semantics(
            button: true,
            child: JellyPress(onTap: onTap, borderRadius: 20, child: card),
          );
  }
}
