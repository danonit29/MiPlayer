import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';

import 'controllers/player_controller.dart';
import 'models/player_models.dart';
import 'theme/mi_theme.dart';
import 'ui/player_shell.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();
  String? verifyOutDir;
  final mediaArgs = <String>[];
  for (final a in args) {
    if (a.startsWith('--verify-out=')) {
      verifyOutDir = a.substring('--verify-out='.length);
    } else {
      mediaArgs.add(a);
    }
  }
  runApp(MiPlayerApp(initialPaths: mediaArgs, verifyOutDir: verifyOutDir));
}

class MiPlayerApp extends StatefulWidget {
  const MiPlayerApp({
    super.key,
    this.initialPaths = const [],
    this.controller,
    this.registerGlobalKeys = true,
    this.verifyOutDir,
  });

  final List<String> initialPaths;
  final PlayerControllerBase? controller;
  final bool registerGlobalKeys;
  final String? verifyOutDir;

  @override
  State<MiPlayerApp> createState() => _MiPlayerAppState();
}

class _MiPlayerAppState extends State<MiPlayerApp> {
  final GlobalKey _repaintKey = GlobalKey();
  PlayerControllerBase? _ownedController;

  PlayerControllerBase get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      final ctrl = PlayerController();
      _ownedController = ctrl;
      if (widget.verifyOutDir != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          unawaited(_runSelfVerification(ctrl, widget.verifyOutDir!));
        });
      } else if (widget.initialPaths.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ctrl.openPaths(widget.initialPaths, playFirst: true);
        });
      }
    }
  }

  Future<void> _captureBoundary(String outPath) async {
    await Future<void>.delayed(const Duration(milliseconds: 120));
    final ctx = _repaintKey.currentContext;
    if (ctx == null || !ctx.mounted) return;
    final boundary = ctx.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1.0);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (byteData != null) {
      await File(outPath).writeAsBytes(byteData.buffer.asUint8List());
    }
  }

  Future<void> _runSelfVerification(
      PlayerController ctrl, String outDir) async {
    final dir = Directory(outDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);

    final report = StringBuffer();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    await _captureBoundary('$outDir/01_welcome.png');
    report.writeln(
        'welcome: engineReady=${ctrl.engineReady} version=${ctrl.engineVersion} texId=${ctrl.textureId}');

    if (widget.initialPaths.isNotEmpty) {
      ctrl.openPaths(widget.initialPaths, playFirst: true);
      for (int i = 0; i < 35; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        if (ctrl.snapshot.state == PlaybackState.playing &&
            ctrl.snapshot.timeMs > 1200) {
          break;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _captureBoundary('$outDir/02_playing.png');
      final playTimeMs = ctrl.snapshot.timeMs;
      report.writeln(
          'playing: state=${ctrl.snapshot.state} timeMs=$playTimeMs durMs=${ctrl.snapshot.durationMs} size=${ctrl.snapshot.videoWidth}x${ctrl.snapshot.videoHeight}');

      // Pause and verify timestamp does not drop to 0
      ctrl.togglePlayPause();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      final pausedTimeMs = ctrl.snapshot.timeMs;
      await _captureBoundary('$outDir/03_paused.png');
      report.writeln(
          'paused: state=${ctrl.snapshot.state} pausedTimeMs=$pausedTimeMs');

      // Seek +1500ms while paused/playing and verify OSD + seek
      ctrl.seekRelativeMs(1500);
      await Future<void>.delayed(const Duration(milliseconds: 350));
      await _captureBoundary('$outDir/04_seek.png');
      final afterSeekMs = ctrl.snapshot.timeMs;
      report.writeln('afterSeek: timeMs=$afterSeekMs');

      // Resume via togglePlayPause and confirm playback continues cleanly
      ctrl.togglePlayPause();
      await Future<void>.delayed(const Duration(milliseconds: 550));
      await _captureBoundary('$outDir/05_resumed.png');
      report.writeln(
          'resumed: state=${ctrl.snapshot.state} timeMs=${ctrl.snapshot.timeMs}');

      // Open Quick Settings panel over live video
      ctrl.setQuickSettingsOpen(true);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      await _captureBoundary('$outDir/06_quick_settings.png');
      ctrl.setQuickSettingsOpen(false);

      // Verify compact Fullscreen Floating Dock
      ctrl.toggleDisplayMode(DisplayMode.fullscreen);
      ctrl.notifyPointerActivity();
      await Future<void>.delayed(const Duration(milliseconds: 450));
      await _captureBoundary('$outDir/07_fullscreen_dock.png');
      report.writeln(
          'fullscreen: mode=${ctrl.displayMode} hudVisible=${ctrl.isHudVisible}');
      ctrl.exitFullscreenOrMini();
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }

    await File('$outDir/report.txt').writeAsString(report.toString());
    await ctrl.closeApplication();
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Exclude semantics on the root shell to avoid Flutter Windows AXTree crashes during resize/fullscreen.
    final shell = ExcludeSemantics(
      child: PlayerShell(
        controller: _controller,
        registerGlobalKeys: widget.registerGlobalKeys,
      ),
    );

    return MaterialApp(
      title: 'MiPlayer',
      debugShowCheckedModeBanner: false,
      theme: buildMiPlayerTheme(),
      home: widget.verifyOutDir != null
          ? RepaintBoundary(key: _repaintKey, child: shell)
          : shell,
    );
  }
}
