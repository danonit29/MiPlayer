import 'package:flutter/services.dart';

/// Communicates with the Win32 C++ runner for the D3D11 native video surface,
/// HRGN overlay cutout, frameless chrome, always-on-top, fullscreen, native file dialogs,
/// and drag-drop.
class HostBridge {
  HostBridge({
    this.onFilesDropped,
    this.onVideoTap,
    this.onVideoDoubleTap,
    this.onVideoHover,
    this.onVideoWheel,
    this.onDockAction,
    this.onDockHover,
  });

  static const MethodChannel _channel = MethodChannel('com.miplayer/host');

  final void Function(List<String> paths)? onFilesDropped;
  final VoidCallback? onVideoTap;
  final VoidCallback? onVideoDoubleTap;
  final VoidCallback? onVideoHover;
  final void Function(int delta)? onVideoWheel;
  final void Function(String action, double value)? onDockAction;
  final void Function(bool hovered)? onDockHover;

  bool _initialized = false;
  String _lastViewportSig = '';
  String _lastDockSig = '';

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onFilesDropped':
          final raw = call.arguments as List<dynamic>? ?? const [];
          final paths = raw.whereType<String>().toList();
          if (paths.isNotEmpty) {
            onFilesDropped?.call(paths);
          }
        case 'onVideoTap':
          onVideoTap?.call();
        case 'onVideoDoubleTap':
          onVideoDoubleTap?.call();
        case 'onVideoHover':
          onVideoHover?.call();
        case 'onVideoWheel':
          final delta = call.arguments as int? ?? 0;
          if (delta != 0) onVideoWheel?.call(delta);
        case 'onDockAction':
          final args = call.arguments as Map<dynamic, dynamic>?;
          final action = args?['action'] as String? ?? '';
          final rawVal = args?['value'];
          final val = rawVal is num ? rawVal.toDouble() : 0.0;
          if (action.isNotEmpty) onDockAction?.call(action, val);
        case 'onDockHover':
          final hovered = call.arguments as bool? ?? false;
          onDockHover?.call(hovered);
      }
      return null;
    });
  }

  Future<int> attachVideoController(int controllerAddress) async {
    try {
      final res = await _channel.invokeMethod<int>(
        'attachVideoController',
        {'address': controllerAddress},
      );
      return res ?? -1;
    } catch (_) {
      return -1;
    }
  }

  Future<void> detachVideoController() async {
    try {
      await _channel.invokeMethod('detachVideoController');
    } catch (_) {}
  }

  Future<void> updateVideoViewport({
    required bool visible,
    required bool hudVisible,
    required Rect stageRect,
    List<Rect> occluders = const [],
  }) async {
    final buf = StringBuffer()
      ..write(visible)
      ..write('|')
      ..write(hudVisible)
      ..write('|')
      ..write(stageRect.left.round())
      ..write(',')
      ..write(stageRect.top.round())
      ..write(',')
      ..write(stageRect.width.round())
      ..write(',')
      ..write(stageRect.height.round());
    for (final r in occluders) {
      buf
        ..write(';')
        ..write(r.left.round())
        ..write(',')
        ..write(r.top.round())
        ..write(',')
        ..write(r.width.round())
        ..write(',')
        ..write(r.height.round());
    }
    final sig = buf.toString();
    if (sig == _lastViewportSig) return;
    _lastViewportSig = sig;

    try {
      await _channel.invokeMethod('updateVideoViewport', {
        'visible': visible,
        'hudVisible': hudVisible,
        'x': stageRect.left,
        'y': stageRect.top,
        'width': stageRect.width,
        'height': stageRect.height,
        'occluders': [
          for (final r in occluders)
            {
              'x': r.left,
              'y': r.top,
              'w': r.width,
              'h': r.height,
            },
        ],
      });
    } catch (_) {}
  }

  Future<void> updateFullscreenDock({
    required bool visible,
    required bool playing,
    required bool muted,
    required bool quickSettingsOpen,
    required int timeMs,
    required int durationMs,
    required int volume,
    required double rate,
    required String timeText,
    required String durationText,
  }) async {
    final sig =
        '$visible|$playing|$muted|$quickSettingsOpen|$timeMs|$durationMs|$volume|${rate.toStringAsFixed(2)}|$timeText|$durationText';
    if (sig == _lastDockSig) return;
    _lastDockSig = sig;

    try {
      await _channel.invokeMethod('updateFullscreenDock', {
        'visible': visible,
        'playing': playing,
        'muted': muted,
        'quickSettingsOpen': quickSettingsOpen,
        'timeMs': timeMs,
        'durationMs': durationMs,
        'volume': volume,
        'rate': rate,
        'timeText': timeText,
        'durationText': durationText,
      });
    } catch (_) {}
  }

  Future<void> startDrag() async {
    try {
      await _channel.invokeMethod('startDrag');
    } catch (_) {}
  }

  Future<void> minimize() async {
    try {
      await _channel.invokeMethod('minimize');
    } catch (_) {}
  }

  Future<bool> toggleMaximize() async {
    try {
      return await _channel.invokeMethod<bool>('toggleMaximize') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> closeWindow() async {
    try {
      await _channel.invokeMethod('closeWindow');
    } catch (_) {}
  }

  Future<bool> setFullscreen(bool fullscreen) async {
    try {
      return await _channel.invokeMethod<bool>(
            'setFullscreen',
            {'fullscreen': fullscreen},
          ) ??
          fullscreen;
    } catch (_) {
      return fullscreen;
    }
  }

  Future<void> setAlwaysOnTop(bool alwaysOnTop) async {
    try {
      await _channel.invokeMethod(
        'setAlwaysOnTop',
        {'alwaysOnTop': alwaysOnTop},
      );
    } catch (_) {}
  }

  Future<void> setWindowBounds({
    int width = 0,
    int height = 0,
    int minWidth = 640,
    int minHeight = 420,
  }) async {
    try {
      await _channel.invokeMethod('setWindowBounds', {
        'width': width,
        'height': height,
        'minWidth': minWidth,
        'minHeight': minHeight,
      });
    } catch (_) {}
  }

  Future<List<String>> pickFiles({
    required String title,
    required String filterName,
    required String filterSpec,
    bool allowMultiple = true,
  }) async {
    try {
      final res = await _channel.invokeMethod<List<dynamic>>('pickFiles', {
        'title': title,
        'allowMultiple': allowMultiple,
        'filterName': filterName,
        'filterSpec': filterSpec,
      });
      return (res ?? const []).whereType<String>().toList();
    } catch (_) {
      return const [];
    }
  }

  Future<String?> saveFile({
    required String title,
    required String defaultName,
    required String filterName,
    required String filterSpec,
  }) async {
    try {
      return await _channel.invokeMethod<String>('saveFile', {
        'title': title,
        'defaultName': defaultName,
        'filterName': filterName,
        'filterSpec': filterSpec,
      });
    } catch (_) {
      return null;
    }
  }
}
