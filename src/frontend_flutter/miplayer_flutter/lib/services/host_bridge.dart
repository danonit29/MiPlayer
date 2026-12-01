import 'package:flutter/services.dart';

/// Communicates with the Win32 C++ runner for PixelBuffer video textures,
/// frameless custom chrome, always-on-top, fullscreen, native file dialogs, and drag-drop.
class HostBridge {
  HostBridge({this.onFilesDropped});

  static const MethodChannel _channel = MethodChannel('com.miplayer/host');

  final void Function(List<String> paths)? onFilesDropped;
  bool _initialized = false;

  void ensureInitialized() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFilesDropped') {
        final raw = call.arguments as List<dynamic>? ?? const [];
        final paths = raw.whereType<String>().toList();
        if (paths.isNotEmpty) {
          onFilesDropped?.call(paths);
        }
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
