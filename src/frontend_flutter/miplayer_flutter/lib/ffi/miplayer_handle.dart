import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:ffi/ffi.dart';

import '../models/player_models.dart';
import 'miplayer_bindings.dart';

/// Thread-safe, leak-free Dart FFI wrapper around a native Rust `MiPlayerController*`.
class MiPlayerHandle implements ffi.Finalizable {
  MiPlayerHandle._(this._bindings, this._ptr, this._snapshotBuf) {
    _finalizer.attach(this, _ptr, detach: this);
  }

  final MiPlayerBindings _bindings;
  ffi.Pointer<ffi.Void> _ptr;
  final ffi.Pointer<MiPlayerSnapshotStruct> _snapshotBuf;
  bool _disposed = false;

  static final ffi.NativeFinalizer _finalizer =
      ffi.NativeFinalizer(_destroyFinalizerPtr.cast());
  static late ffi.Pointer<ffi.NativeFunction<ffi.Void Function(ffi.Pointer<ffi.Void>)>>
      _destroyFinalizerPtr;
  static bool _finalizerInitialized = false;

  static ffi.DynamicLibrary loadCoreLibrary() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = <String>[
      '$exeDir${Platform.pathSeparator}miplayer_core.dll',
      'J:\\MiPlayer\\target\\release\\miplayer_core.dll',
      'J:\\MiPlayer\\target\\debug\\miplayer_core.dll',
      'miplayer_core.dll',
    ];
    for (final path in candidates) {
      if (path == 'miplayer_core.dll' || File(path).existsSync()) {
        try {
          return ffi.DynamicLibrary.open(path);
        } catch (_) {
          // Try next candidate
        }
      }
    }
    return ffi.DynamicLibrary.open('miplayer_core.dll');
  }

  static MiPlayerHandle create({String? vlcDir}) {
    final lib = loadCoreLibrary();
    final bindings = MiPlayerBindings(lib);
    if (!_finalizerInitialized) {
      _destroyFinalizerPtr = bindings.destroyPtr;
      _finalizerInitialized = true;
    }

    final vlcPtr =
        vlcDir != null ? vlcDir.toNativeUtf8(allocator: calloc) : ffi.nullptr;
    try {
      final ptr = bindings.create(vlcPtr);
      if (ptr == ffi.nullptr) {
        throw StateError('miplayer_create returned null pointer');
      }
      final snapBuf = calloc<MiPlayerSnapshotStruct>();
      return MiPlayerHandle._(bindings, ptr, snapBuf);
    } finally {
      if (vlcPtr != ffi.nullptr) {
        calloc.free(vlcPtr);
      }
    }
  }

  int get rawAddress => _ptr.address;
  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _finalizer.detach(this);
    if (_ptr != ffi.nullptr) {
      final destroyFn = _bindings.destroyPtr
          .asFunction<void Function(ffi.Pointer<ffi.Void>)>();
      destroyFn(_ptr);
      _ptr = ffi.nullptr;
    }
    calloc.free(_snapshotBuf);
  }

  String _takeRustString(ffi.Pointer<Utf8> ptr) {
    if (ptr == ffi.nullptr) return '';
    try {
      return ptr.toDartString();
    } finally {
      _bindings.stringFree(ptr);
    }
  }

  int _withUtf8(String value, int Function(ffi.Pointer<Utf8>) fn) {
    if (_disposed) return -5;
    final ptr = value.toNativeUtf8(allocator: calloc);
    try {
      return fn(ptr);
    } finally {
      calloc.free(ptr);
    }
  }

  bool get isEngineReady => !_disposed && _bindings.isEngineReady(_ptr) == 1;

  String get engineVersion =>
      _disposed ? '' : _takeRustString(_bindings.getEngineVersion(_ptr));

  String get lastError =>
      _disposed ? '' : _takeRustString(_bindings.getLastError(_ptr));

  int openUri(String uri, {bool addToPlaylist = true}) =>
      _withUtf8(uri, (p) => _bindings.openUri(_ptr, p, addToPlaylist ? 1 : 0));

  int play() => _disposed ? -5 : _bindings.play(_ptr);

  int setPaused(bool paused) =>
      _disposed ? -5 : _bindings.pause(_ptr, paused ? 1 : 0);

  int togglePlayPause() => _disposed ? -5 : _bindings.togglePlayPause(_ptr);

  int stop() => _disposed ? -5 : _bindings.stop(_ptr);

  int seekTimeMs(int timeMs) =>
      _disposed ? -5 : _bindings.seekTimeMs(_ptr, timeMs < 0 ? 0 : timeMs);

  int seekPosition(double pos) =>
      _disposed ? -5 : _bindings.seekPosition(_ptr, pos.clamp(0.0, 1.0));

  int setVolume(int vol) =>
      _disposed ? -5 : _bindings.setVolume(_ptr, vol.clamp(0, 200));

  int setMute(bool muted) =>
      _disposed ? -5 : _bindings.setMute(_ptr, muted ? 1 : 0);

  int setRate(double rate) =>
      _disposed ? -5 : _bindings.setRate(_ptr, rate.clamp(0.25, 4.0));

  int setAspectRatio(String ratio) =>
      _withUtf8(ratio, (p) => _bindings.setAspectRatio(_ptr, p));

  int loadSubtitleFile(String path) =>
      _withUtf8(path, (p) => _bindings.loadSubtitleFile(_ptr, p));

  int setSubtitleDelayMs(int delayMs) =>
      _disposed ? -5 : _bindings.setSubtitleDelayMs(_ptr, delayMs);

  String getActiveSubtitleText() =>
      _disposed ? '' : _takeRustString(_bindings.getActiveSubtitleText(_ptr));

  int setEqualizerPreset(int presetIndex) =>
      _disposed ? -5 : _bindings.setEqualizerPreset(_ptr, presetIndex);

  int takeSnapshot(String outPath) =>
      _withUtf8(outPath, (p) => _bindings.takeSnapshot(_ptr, p));

  int setVideoAdjust({
    required bool enabled,
    required double contrast,
    required double brightness,
    required double saturation,
    required double gamma,
  }) {
    if (_disposed) return -5;
    return _bindings.setVideoAdjust(
      _ptr,
      enabled ? 1 : 0,
      contrast,
      brightness,
      saturation,
      gamma,
    );
  }

  PlayerSnapshot tickAndSnapshot() {
    if (_disposed) return PlayerSnapshot.empty;
    _bindings.tick(_ptr);
    final rc = _bindings.getSnapshot(_ptr, _snapshotBuf);
    if (rc != 0) return PlayerSnapshot.empty;

    final s = _snapshotBuf.ref;
    return PlayerSnapshot(
      state: PlaybackState.fromCode(s.state),
      isMuted: s.isMuted != 0,
      isSeekable: s.isSeekable != 0,
      hasVideo: s.hasVideo != 0,
      volume: s.volume,
      rate: s.rate,
      position: s.position,
      bufferingPct: s.bufferingPct,
      timeMs: s.timeMs,
      durationMs: s.durationMs,
      videoWidth: s.videoWidth,
      videoHeight: s.videoHeight,
      subtitleDelayMs: s.subtitleDelayMs,
      audioDelayMs: s.audioDelayMs,
      playlistIndex: s.playlistIndex,
      playlistCount: s.playlistCount,
      repeatMode: MiRepeatMode.fromCode(s.repeatMode),
      shuffle: s.shuffle != 0,
      spuCount: s.spuCount,
      audioTrackCount: s.audioTrackCount,
    );
  }

  int playlistAdd(String uri, {String? title}) {
    if (_disposed) return -5;
    final uriPtr = uri.toNativeUtf8(allocator: calloc);
    final titlePtr =
        title != null ? title.toNativeUtf8(allocator: calloc) : ffi.nullptr;
    try {
      return _bindings.playlistAdd(_ptr, uriPtr, titlePtr);
    } finally {
      calloc.free(uriPtr);
      if (titlePtr != ffi.nullptr) calloc.free(titlePtr);
    }
  }

  int playlistLoadM3u(String path) =>
      _withUtf8(path, (p) => _bindings.playlistLoadM3u(_ptr, p));

  int playlistSaveM3u(String path) =>
      _withUtf8(path, (p) => _bindings.playlistSaveM3u(_ptr, p));

  int playlistRemove(int index) =>
      _disposed ? -5 : _bindings.playlistRemove(_ptr, index);

  int playlistClear() => _disposed ? -5 : _bindings.playlistClear(_ptr);

  int playlistPlayIndex(int index) =>
      _disposed ? -5 : _bindings.playlistPlayIndex(_ptr, index);

  int playlistNext() => _disposed ? -5 : _bindings.playlistNext(_ptr);

  int playlistPrev() => _disposed ? -5 : _bindings.playlistPrev(_ptr);

  int playlistSetRepeat(MiRepeatMode mode) =>
      _disposed ? -5 : _bindings.playlistSetRepeat(_ptr, mode.code);

  int playlistSetShuffle(bool shuffle) =>
      _disposed ? -5 : _bindings.playlistSetShuffle(_ptr, shuffle ? 1 : 0);

  List<PlaylistItem> getPlaylist({int activeIndex = -1}) {
    if (_disposed) return const [];
    final raw = _takeRustString(_bindings.playlistGetJson(_ptr));
    if (raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return [
        for (int i = 0; i < list.length; i++)
          PlaylistItem.fromJson(list[i] as Map<String, dynamic>)
              .copyWith(isActive: i == activeIndex),
      ];
    } catch (_) {
      return const [];
    }
  }

  List<RecentMediaItem> getRecentMedia() {
    if (_disposed) return const [];
    final raw = _takeRustString(_bindings.getRecentJson(_ptr));
    if (raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(RecentMediaItem.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  MediaTracks getTracks() {
    if (_disposed) return const MediaTracks();
    final raw = _takeRustString(_bindings.getTracksJson(_ptr));
    if (raw.isEmpty) return const MediaTracks();
    try {
      return MediaTracks.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return const MediaTracks();
    }
  }

  int setAudioTrack(int trackId) =>
      _disposed ? -5 : _bindings.setAudioTrack(_ptr, trackId);

  int setSpuTrack(int trackId) =>
      _disposed ? -5 : _bindings.setSpuTrack(_ptr, trackId);
}
