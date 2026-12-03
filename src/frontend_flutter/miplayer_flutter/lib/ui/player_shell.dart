import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controllers/player_controller.dart';
import '../models/player_models.dart';
import '../theme/mi_theme.dart';
import 'cinema_controls.dart';
import 'playlist_sidebar.dart';
import 'title_bar.dart';
import 'video_stage.dart';

class PlayerShell extends StatefulWidget {
  const PlayerShell({
    super.key,
    required this.controller,
    this.registerGlobalKeys = true,
  });

  final PlayerControllerBase controller;
  final bool registerGlobalKeys;

  @override
  State<PlayerShell> createState() => _PlayerShellState();
}

class _PlayerShellState extends State<PlayerShell> {
  final FocusNode _rootFocusNode = FocusNode();

  @override
  void dispose() {
    _rootFocusNode.dispose();
    super.dispose();
  }

  bool _isTypingInTextField() {
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    if (ctx == null) return false;
    if (ctx.widget is EditableText) return true;
    return ctx.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.registerGlobalKeys) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_isTypingInTextField()) return KeyEventResult.ignored;

    final c = widget.controller;
    final key = event.logicalKey;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    if (key == LogicalKeyboardKey.arrowLeft) {
      c.seekRelativeMs(shift ? -30000 : -10000);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      c.seekRelativeMs(shift ? 30000 : 10000);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      c.adjustVolume(5);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      c.adjustVolume(-5);
      return KeyEventResult.handled;
    }

    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.space) {
      c.togglePlayPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      c.toggleMute();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      c.toggleDisplayMode(DisplayMode.fullscreen);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      c.exitFullscreenOrMini();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyT) {
      c.toggleDisplayMode(DisplayMode.theater);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyP) {
      c.togglePlaylist();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyS) {
      c.captureSnapshot();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyA) {
      c.cycleAbRepeat();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyG) {
      c.adjustSubtitleDelay(-100);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyH) {
      c.adjustSubtitleDelay(100);
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Future<void> _showOpenUrlDialog() async {
    final textCtrl = TextEditingController();
    widget.controller.setModalOverlayOpen(true);
    String? url;
    try {
      url = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: MiColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: MiColors.border),
          ),
          title: const Text(
            'Mở đường dẫn URL / Stream',
            style: TextStyle(
              color: MiColors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: textCtrl,
              autofocus: true,
              style:
                  const TextStyle(color: MiColors.textPrimary, fontSize: 13.5),
              decoration: InputDecoration(
                hintText: 'https://... hoặc rtsp://...',
                hintStyle: const TextStyle(color: MiColors.textMuted),
                filled: true,
                fillColor: MiColors.bgPrimary,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: MiColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: const BorderSide(color: MiColors.primaryRed),
                ),
              ),
              onSubmitted: (v) => Navigator.of(ctx).pop(v),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Hủy',
                  style: TextStyle(color: MiColors.textSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: MiColors.primaryRed,
                foregroundColor: Colors.white,
              ),
              onPressed: () => Navigator.of(ctx).pop(textCtrl.text),
              child: const Text('Phát ngay'),
            ),
          ],
        ),
      );
    } finally {
      widget.controller.setModalOverlayOpen(false);
      textCtrl.dispose();
    }
    if (url != null && url.trim().isNotEmpty) {
      widget.controller.openUrl(url);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        return LayoutBuilder(
          builder: (context, constraints) {
            final isFullscreen = c.displayMode == DisplayMode.fullscreen;
            final isMini = c.displayMode == DisplayMode.mini;
            final isCompact = constraints.maxWidth < 760;
            final showSidebar = c.isPlaylistOpen &&
                !isFullscreen &&
                !isMini &&
                constraints.maxWidth >= 700;

            final floatingControls =
                (isFullscreen && !c.usesNativeFullscreenDock)
                    ? CinemaControls(
                        controller: c,
                        floatingOverlay: true,
                        compact: isCompact,
                      )
                    : null;

            return Focus(
              focusNode: _rootFocusNode,
              autofocus: true,
              onKeyEvent: _handleKeyEvent,
              child: Scaffold(
                backgroundColor: MiColors.bgPrimary,
                body: Column(
                  children: [
                    if (!isFullscreen)
                      MiTitleBar(
                        controller: c,
                        onOpenUrlDialog: _showOpenUrlDialog,
                        compact: isCompact,
                      ),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: VideoStage(
                              controller: c,
                              floatingControls: floatingControls,
                            ),
                          ),
                          if (showSidebar) PlaylistSidebar(controller: c),
                        ],
                      ),
                    ),
                    if (!isFullscreen)
                      CinemaControls(
                        controller: c,
                        floatingOverlay: false,
                        compact: isCompact,
                      ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}
