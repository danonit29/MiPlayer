import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../ffi/miplayer_handle.dart';
import '../models/player_models.dart';
import '../services/host_bridge.dart';
import '../theme/mi_theme.dart';

/// Backend-agnostic interface allowing clean widget testing with fake controllers
/// as well as full native Rust + LibVLC playback in production.
abstract class PlayerControllerBase extends ChangeNotifier {
  PlayerSnapshot get snapshot;
  List<PlaylistItem> get filteredPlaylist;
  List<PlaylistItem> get playlist;
  List<RecentMediaItem> get recentMedia;
  MediaTracks get tracks;

  int get textureId;
  bool get engineReady;
  String get engineVersion;
  String get statusError;

  String get currentTitle;
  String get currentUri;
  String get liveSubtitleText;
  String get searchQuery;
  PlaylistSortMode get sortMode;
  DisplayMode get displayMode;
  bool get isPlaylistOpen;
  bool get isQuickSettingsOpen;
  bool get isAlwaysOnTop;
  bool get isHudVisible;
  bool get showRemainingTime;

  bool get isAdjustEnabled;
  double get brightness;
  double get contrast;
  double get saturation;
  double get gamma;
  String get selectedAspectRatio;
  int get selectedEqPreset;
  int get selectedAudioTrackId;
  int get selectedSpuTrackId;

  int? get abStartMs;
  int? get abEndMs;
  OsdPayload? get activeOsd;
  bool get hasActiveMedia;
  bool get usesNativeFullscreenDock => false;

  void openPaths(List<String> paths, {bool playFirst = true});
  void openUrl(String url);
  void playRecent(RecentMediaItem item);
  void playPlaylistIndex(int rawIndex);
  void removePlaylistIndex(int rawIndex);
  void clearPlaylist();
  void setSearchQuery(String q);
  void setSortMode(PlaylistSortMode mode);

  void togglePlayPause();
  void stopPlayback();
  void seekRelativeMs(int deltaMs);
  void seekAbsoluteMs(int targetMs);
  void seekNormalized(double ratio);
  void beginScrubbing();
  void endScrubbing(double ratio);

  void setVolume(int vol);
  void adjustVolume(int delta);
  void toggleMute();
  void setRate(double rate);
  void nextTrack();
  void prevTrack();
  void cycleRepeatMode();
  void toggleShuffle();

  void toggleDisplayMode(DisplayMode mode);
  void exitFullscreenOrMini();
  void togglePlaylist();
  void setQuickSettingsOpen(bool open);
  void toggleAlwaysOnTop();
  void toggleRemainingTime();
  void notifyPointerActivity();
  void notifyMouseExitedViewport();
  void setControlsHovered(bool hovered);
  void setModalOverlayOpen(bool open);
  void setGlobalOccluder(String id, Rect globalRect);
  void clearGlobalOccluder(String id);
  void syncVideoViewport(Rect stageRect, List<Rect> overlayRects);

  void setAspectRatio(String ratio);
  void setEqualizerPreset(int presetIdx);
  void updateVideoAdjust({
    bool? enabled,
    double? brightness,
    double? contrast,
    double? saturation,
    double? gamma,
  });
  void resetVideoAdjust();
  void selectAudioTrack(int trackId);
  void selectSpuTrack(int trackId);
  void adjustSubtitleDelay(int deltaMs);
  void cycleAbRepeat();

  Future<void> pickAndOpenMedia();
  Future<void> pickAndAddPlaylistFiles();
  Future<void> pickAndLoadM3u();
  Future<void> savePlaylistM3u();
  Future<void> pickAndLoadSubtitle();
  Future<void> captureSnapshot();

  Future<void> startWindowDrag();
  Future<void> minimizeWindow();
  Future<void> toggleMaximizeWindow();
  Future<void> closeApplication();
}

class PlayerController extends PlayerControllerBase {
  PlayerController({String? vlcDir, this.autoAttachHost = true}) {
    _host = HostBridge(
      onFilesDropped: _handleDroppedFiles,
      onVideoTap: _handleVideoTap,
      onVideoDoubleTap: _handleVideoDoubleTap,
      onVideoHover: notifyPointerActivity,
      onVideoWheel: _handleVideoWheel,
      onDockAction: _handleDockAction,
      onDockHover: setControlsHovered,
    );
    _handle = MiPlayerHandle.create(vlcDir: vlcDir);
    _engineReady = _handle.isEngineReady;
    _engineVersion = _handle.engineVersion;
    _statusError = _engineReady ? '' : _handle.lastError;
    _recentMedia = _handle.getRecentMedia();
    _snapshot = _handle.tickAndSnapshot();

    if (autoAttachHost) {
      _host.ensureInitialized();
      unawaited(_attachVideoSurface());
    }

    _pollTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _onPollTick();
    });
  }

  static const Set<String> _subtitleExts = {'.srt', '.ass', '.ssa', '.vtt'};
  static const Set<String> _playlistExts = {'.m3u', '.m3u8'};

  final bool autoAttachHost;
  late final HostBridge _host;
  late final MiPlayerHandle _handle;
  Timer? _pollTimer;
  Timer? _osdTimer;
  Timer? _hudTimer;
  Timer? _singleTapTimer;

  int _textureId = -1;
  bool _engineReady = false;
  String _engineVersion = '';
  String _statusError = '';
  bool _isModalOverlayOpen = false;
  final Map<String, Rect> _globalOccluders = {};

  PlayerSnapshot _snapshot = PlayerSnapshot.empty;
  List<PlaylistItem> _playlist = const [];
  List<RecentMediaItem> _recentMedia = const [];
  MediaTracks _tracks = const MediaTracks();

  String _liveSubtitleText = '';
  String _searchQuery = '';
  PlaylistSortMode _sortMode = PlaylistSortMode.manual;
  DisplayMode _displayMode = DisplayMode.normal;
  bool _isPlaylistOpen = true;
  bool _isQuickSettingsOpen = false;
  bool _isAlwaysOnTop = false;
  bool _isHudVisible = true;
  bool _isHoveringControls = false;
  bool _showRemainingTime = false;
  bool _isScrubbing = false;

  bool _isAdjustEnabled = false;
  double _brightness = 1.0;
  double _contrast = 1.0;
  double _saturation = 1.0;
  double _gamma = 1.0;
  String _selectedAspectRatio = '';
  int _selectedEqPreset = -1;
  int _selectedAudioTrackId = -1;
  int _selectedSpuTrackId = -1;

  int? _abStartMs;
  int? _abEndMs;
  OsdPayload? _activeOsd;

  /// Guards against accidental restart-from-zero when resuming from Stopped/Ended
  /// or when an async open/resume completes.
  int _resumePositionMs = 0;
  int _pendingRestoreSeekMs = -1;
  int _tracksPollCounter = 0;
  int _playlistPollCounter = 0;
  int _lastPlaylistCount = -1;
  int _lastPlaylistIndex = -2;

  @override
  PlayerSnapshot get snapshot => _snapshot;
  @override
  List<PlaylistItem> get playlist => _playlist;
  @override
  List<RecentMediaItem> get recentMedia => _recentMedia;
  @override
  MediaTracks get tracks => _tracks;
  @override
  int get textureId => _textureId;
  @override
  bool get engineReady => _engineReady;
  @override
  String get engineVersion => _engineVersion;
  @override
  String get statusError => _statusError;
  @override
  String get liveSubtitleText => _liveSubtitleText;
  @override
  String get searchQuery => _searchQuery;
  @override
  PlaylistSortMode get sortMode => _sortMode;
  @override
  DisplayMode get displayMode => _displayMode;
  @override
  bool get isPlaylistOpen => _isPlaylistOpen;
  @override
  bool get isQuickSettingsOpen => _isQuickSettingsOpen;
  @override
  bool get isAlwaysOnTop => _isAlwaysOnTop;
  @override
  bool get isHudVisible => _isHudVisible;
  @override
  bool get showRemainingTime => _showRemainingTime;
  @override
  bool get isAdjustEnabled => _isAdjustEnabled;
  @override
  double get brightness => _brightness;
  @override
  double get contrast => _contrast;
  @override
  double get saturation => _saturation;
  @override
  double get gamma => _gamma;
  @override
  String get selectedAspectRatio => _selectedAspectRatio;
  @override
  int get selectedEqPreset => _selectedEqPreset;
  @override
  int get selectedAudioTrackId => _selectedAudioTrackId;
  @override
  int get selectedSpuTrackId => _selectedSpuTrackId;
  @override
  int? get abStartMs => _abStartMs;
  @override
  int? get abEndMs => _abEndMs;
  @override
  OsdPayload? get activeOsd => _activeOsd;

  @override
  bool get hasActiveMedia =>
      _snapshot.state.isActiveSession ||
      (_snapshot.playlistIndex >= 0 &&
          _snapshot.playlistIndex < _playlist.length &&
          _snapshot.state != PlaybackState.idle &&
          _snapshot.state != PlaybackState.stopped);

  @override
  bool get usesNativeFullscreenDock => autoAttachHost;

  void _handleDockAction(String action, double value) {
    switch (action) {
      case 'playPause':
        togglePlayPause();
      case 'prev':
        prevTrack();
      case 'next':
        nextTrack();
      case 'seekBack10':
        seekRelativeMs(-10000);
      case 'seekFwd10':
        seekRelativeMs(10000);
      case 'seekTo':
        seekNormalized(value);
      case 'setVolume':
        setVolume(value.round());
      case 'toggleMute':
        toggleMute();
      case 'cycleSpeed':
        const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
        var nextIdx = 2;
        for (int i = 0; i < speeds.length; i++) {
          if ((_snapshot.rate - speeds[i]).abs() < 0.05) {
            nextIdx = (i + 1) % speeds.length;
            break;
          }
        }
        setRate(speeds[nextIdx]);
      case 'toggleQuickSettings':
        setQuickSettingsOpen(!_isQuickSettingsOpen);
      case 'exitFullscreen':
        exitFullscreenOrMini();
        return;
    }
    notifyPointerActivity();
  }

  void _syncNativeFullscreenDock() {
    if (!autoAttachHost) return;
    final durMs = _snapshot.durationMs;
    final curMs = _snapshot.timeMs;
    final rightText = _showRemainingTime && durMs > 0
        ? '-${formatDurationMs((durMs - curMs).clamp(0, durMs))}'
        : formatDurationMs(durMs);
    unawaited(_host.updateFullscreenDock(
      visible: _displayMode == DisplayMode.fullscreen && _isHudVisible,
      playing: _snapshot.state.isPlaying,
      muted: _snapshot.isMuted,
      quickSettingsOpen: _isQuickSettingsOpen,
      timeMs: curMs,
      durationMs: durMs,
      volume: _snapshot.volume,
      rate: _snapshot.rate,
      timeText: formatDurationMs(curMs),
      durationText: rightText,
    ));
  }

  @override
  void notifyListeners() {
    super.notifyListeners();
    _syncNativeFullscreenDock();
  }

  @override
  String get currentUri {
    final idx = _snapshot.playlistIndex;
    if (idx >= 0 && idx < _playlist.length) {
      return _playlist[idx].uri;
    }
    return '';
  }

  @override
  String get currentTitle {
    final idx = _snapshot.playlistIndex;
    if (idx >= 0 && idx < _playlist.length) {
      return _playlist[idx].title;
    }
    return 'MiPlayer';
  }

  @override
  List<PlaylistItem> get filteredPlaylist {
    final q = _searchQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? List<PlaylistItem>.from(_playlist)
        : _playlist
            .where((item) =>
                item.title.toLowerCase().contains(q) ||
                item.uri.toLowerCase().contains(q))
            .toList();

    switch (_sortMode) {
      case PlaylistSortMode.manual:
        break;
      case PlaylistSortMode.nameAsc:
        filtered.sort(
            (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case PlaylistSortMode.nameDesc:
        filtered.sort(
            (a, b) => b.title.toLowerCase().compareTo(a.title.toLowerCase()));
      case PlaylistSortMode.durationDesc:
        filtered.sort((a, b) => b.durationMs.compareTo(a.durationMs));
    }
    return filtered;
  }

  Future<void> _attachVideoSurface() async {
    final id = await _host.attachVideoController(_handle.rawAddress);
    if (id >= 0) {
      _textureId = id;
      notifyListeners();
    }
  }

  void _handleVideoTap() {
    if (!hasActiveMedia) return;
    _singleTapTimer?.cancel();
    _singleTapTimer = Timer(const Duration(milliseconds: 190), () {
      if (hasActiveMedia) {
        togglePlayPause();
      }
    });
  }

  void _handleVideoDoubleTap() {
    _singleTapTimer?.cancel();
    toggleDisplayMode(DisplayMode.fullscreen);
  }

  void _handleVideoWheel(int delta) {
    adjustVolume(delta > 0 ? 5 : -5);
  }

  @override
  void setModalOverlayOpen(bool open) {
    if (_isModalOverlayOpen == open) return;
    _isModalOverlayOpen = open;
    notifyListeners();
  }

  @override
  void setGlobalOccluder(String id, Rect globalRect) {
    final prev = _globalOccluders[id];
    if (prev != null &&
        (prev.left - globalRect.left).abs() < 0.5 &&
        (prev.top - globalRect.top).abs() < 0.5 &&
        (prev.width - globalRect.width).abs() < 0.5 &&
        (prev.height - globalRect.height).abs() < 0.5) {
      return;
    }
    _globalOccluders[id] = globalRect;
    notifyListeners();
  }

  @override
  void clearGlobalOccluder(String id) {
    if (_globalOccluders.remove(id) != null) {
      _scheduleHudAutoHide();
      notifyListeners();
    }
  }

  @override
  void syncVideoViewport(Rect stageRect, List<Rect> overlayRects) {
    if (!autoAttachHost) return;
    final visible = hasActiveMedia && !_isModalOverlayOpen;
    final combined = List<Rect>.from(overlayRects);
    if (_globalOccluders.isNotEmpty) {
      final localBounds = Offset.zero & stageRect.size;
      for (final globalRect in _globalOccluders.values) {
        final local = globalRect.shift(-stageRect.topLeft);
        final clipped = local.intersect(localBounds);
        if (!clipped.isEmpty && clipped.width > 1 && clipped.height > 1) {
          combined.add(clipped);
        }
      }
    }
    unawaited(_host.updateVideoViewport(
      visible: visible,
      hudVisible: _isHudVisible,
      stageRect: stageRect,
      occluders: combined,
    ));
  }

  void _onPollTick() {
    if (_handle.isDisposed) return;

    final nextSnap = _handle.tickAndSnapshot();
    _snapshot = nextSnap;

    // Remember real playback position so resume NEVER silently resets to 0.
    if (nextSnap.state.isPlaying && nextSnap.timeMs > 400 && !_isScrubbing) {
      _resumePositionMs = nextSnap.timeMs;
    }

    // Apply delayed restore seek once LibVLC reaches Playing state.
    if (_pendingRestoreSeekMs > 0 && nextSnap.state == PlaybackState.playing) {
      final seekTarget = _pendingRestoreSeekMs;
      _pendingRestoreSeekMs = -1;
      _handle.seekTimeMs(seekTarget);
    }

    // Enforce A-B Repeat loop safely.
    if (_abStartMs != null &&
        _abEndMs != null &&
        _abEndMs! > _abStartMs! + 300 &&
        nextSnap.state.isPlaying &&
        nextSnap.timeMs >= _abEndMs!) {
      _handle.seekTimeMs(_abStartMs!);
    }

    // Refresh playlist whenever index/count changes or periodically for durations.
    _playlistPollCounter++;
    if (nextSnap.playlistCount != _lastPlaylistCount ||
        nextSnap.playlistIndex != _lastPlaylistIndex ||
        _playlistPollCounter >= 15) {
      _playlistPollCounter = 0;
      _lastPlaylistCount = nextSnap.playlistCount;
      _lastPlaylistIndex = nextSnap.playlistIndex;
      _playlist = _handle.getPlaylist(activeIndex: nextSnap.playlistIndex);
    }

    // Refresh audio/subtitle tracks periodically while media is active.
    _tracksPollCounter++;
    if (nextSnap.state.isActiveSession && _tracksPollCounter >= 20) {
      _tracksPollCounter = 0;
      _tracks = _handle.getTracks();
    }

    _liveSubtitleText = nextSnap.state.isActiveSession
        ? _handle.getActiveSubtitleText()
        : '';

    notifyListeners();
  }

  void _showOsd(
    String title, {
    String? subtitle,
    IconData icon = Icons.info_outline_rounded,
    double? progress,
  }) {
    _activeOsd = OsdPayload(
      title: title,
      subtitle: subtitle,
      icon: icon,
      progress: progress,
    );
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(milliseconds: 1600), () {
      _activeOsd = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void _scheduleHudAutoHide() {
    _hudTimer?.cancel();
    if (_displayMode != DisplayMode.fullscreen ||
        _isQuickSettingsOpen ||
        _isHoveringControls ||
        _globalOccluders.isNotEmpty) {
      return;
    }
    _hudTimer = Timer(const Duration(milliseconds: 1000), () {
      if (_displayMode == DisplayMode.fullscreen &&
          !_isQuickSettingsOpen &&
          !_isHoveringControls &&
          _globalOccluders.isEmpty) {
        _isHudVisible = false;
        notifyListeners();
      }
    });
  }

  @override
  void notifyPointerActivity() {
    if (!_isHudVisible) {
      _isHudVisible = true;
      notifyListeners();
    }
    _scheduleHudAutoHide();
  }

  @override
  void notifyMouseExitedViewport() {
    if (_displayMode == DisplayMode.fullscreen &&
        !_isQuickSettingsOpen &&
        !_isHoveringControls &&
        _globalOccluders.isEmpty) {
      _hudTimer?.cancel();
      _hudTimer = Timer(const Duration(milliseconds: 450), () {
        if (!_isHoveringControls && _globalOccluders.isEmpty) {
          _isHudVisible = false;
          notifyListeners();
        }
      });
    }
  }

  @override
  void setControlsHovered(bool hovered) {
    if (_isHoveringControls == hovered) return;
    _isHoveringControls = hovered;
    if (hovered) {
      _hudTimer?.cancel();
      if (!_isHudVisible) {
        _isHudVisible = true;
        notifyListeners();
      }
    } else {
      _scheduleHudAutoHide();
    }
  }

  void _handleDroppedFiles(List<String> paths) {
    openPaths(paths, playFirst: true);
  }

  @override
  void openPaths(List<String> paths, {bool playFirst = true}) {
    if (paths.isEmpty) return;

    final mediaFiles = <String>[];
    final subtitleFiles = <String>[];
    final playlistFiles = <String>[];

    for (final raw in paths) {
      final path = raw.trim();
      if (path.isEmpty) continue;
      final lower = path.toLowerCase();
      final dotIdx = lower.lastIndexOf('.');
      final ext = dotIdx >= 0 ? lower.substring(dotIdx) : '';
      if (_subtitleExts.contains(ext)) {
        subtitleFiles.add(path);
      } else if (_playlistExts.contains(ext)) {
        playlistFiles.add(path);
      } else {
        mediaFiles.add(path);
      }
    }

    for (final m3u in playlistFiles) {
      _handle.playlistLoadM3u(m3u);
    }

    if (mediaFiles.isNotEmpty) {
      if (playFirst) {
        _resumePositionMs = 0;
        _pendingRestoreSeekMs = -1;
        _abStartMs = null;
        _abEndMs = null;
        _handle.openUri(mediaFiles.first, addToPlaylist: true);
        for (int i = 1; i < mediaFiles.length; i++) {
          _handle.playlistAdd(mediaFiles[i]);
        }
        _autoLoadCompanionSubtitle(mediaFiles.first);
        _showOsd(
          'Đang mở media',
          subtitle: File(mediaFiles.first).uri.pathSegments.lastOrNull ??
              mediaFiles.first,
          icon: Icons.play_circle_filled_rounded,
        );
      } else {
        for (final m in mediaFiles) {
          _handle.playlistAdd(m);
        }
        _showOsd(
          'Đã thêm vào danh sách',
          subtitle: '${mediaFiles.length} mục mới',
          icon: Icons.playlist_add_rounded,
        );
      }
    } else if (playlistFiles.isNotEmpty && playFirst) {
      _playlist = _handle.getPlaylist(activeIndex: 0);
      if (_playlist.isNotEmpty) {
        _handle.playlistPlayIndex(0);
      }
    }

    for (final sub in subtitleFiles) {
      _handle.loadSubtitleFile(sub);
      _showOsd(
        'Đã nạp phụ đề',
        subtitle: File(sub).uri.pathSegments.lastOrNull ?? sub,
        icon: Icons.subtitles_rounded,
      );
    }

    _syncAfterMutation();
  }

  void _autoLoadCompanionSubtitle(String mediaPath) {
    final dotIdx = mediaPath.lastIndexOf('.');
    if (dotIdx <= 0) return;
    final stem = mediaPath.substring(0, dotIdx);
    for (final ext in _subtitleExts) {
      final candidate = '$stem$ext';
      if (File(candidate).existsSync()) {
        _handle.loadSubtitleFile(candidate);
        break;
      }
    }
  }

  @override
  void openUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _resumePositionMs = 0;
    _pendingRestoreSeekMs = -1;
    _abStartMs = null;
    _abEndMs = null;
    _handle.openUri(trimmed, addToPlaylist: true);
    _showOsd('Mở luồng mạng', subtitle: trimmed, icon: Icons.link_rounded);
    _syncAfterMutation();
  }

  @override
  void playRecent(RecentMediaItem item) {
    _abStartMs = null;
    _abEndMs = null;
    _resumePositionMs = item.lastPositionMs;
    _pendingRestoreSeekMs =
        item.lastPositionMs > 1500 ? item.lastPositionMs : -1;
    _handle.openUri(item.uri, addToPlaylist: true);
    _showOsd(
      'Tiếp tục phát',
      subtitle: item.title,
      icon: Icons.history_rounded,
    );
    _syncAfterMutation();
  }

  @override
  void playPlaylistIndex(int rawIndex) {
    _resumePositionMs = 0;
    _pendingRestoreSeekMs = -1;
    _abStartMs = null;
    _abEndMs = null;
    _handle.playlistPlayIndex(rawIndex);
    _syncAfterMutation();
  }

  @override
  void removePlaylistIndex(int rawIndex) {
    _handle.playlistRemove(rawIndex);
    _syncAfterMutation();
  }

  @override
  void clearPlaylist() {
    _handle.playlistClear();
    _handle.stop();
    _resumePositionMs = 0;
    _abStartMs = null;
    _abEndMs = null;
    _syncAfterMutation();
  }

  @override
  void setSearchQuery(String q) {
    _searchQuery = q;
    notifyListeners();
  }

  @override
  void setSortMode(PlaylistSortMode mode) {
    _sortMode = mode;
    notifyListeners();
  }

  @override
  void togglePlayPause() {
    final state = _snapshot.state;
    if (state == PlaybackState.playing) {
      // Strictly pause (never stop!), preserving frame & exact timestamp.
      _resumePositionMs = _snapshot.timeMs > 0 ? _snapshot.timeMs : _resumePositionMs;
      _handle.setPaused(true);
      _showOsd('Tạm dừng',
          subtitle: formatDurationMs(_resumePositionMs),
          icon: Icons.pause_rounded);
    } else if (state == PlaybackState.paused) {
      // Resume from exact paused frame.
      _handle.setPaused(false);
      _showOsd('Tiếp tục phát',
          subtitle: formatDurationMs(_snapshot.timeMs),
          icon: Icons.play_arrow_rounded);
    } else if (state == PlaybackState.stopped || state == PlaybackState.ended) {
      // If user clicked Play after Stop, restore saved timestamp instead of jumping to 0.
      if (state == PlaybackState.stopped && _resumePositionMs > 500) {
        _pendingRestoreSeekMs = _resumePositionMs;
      } else {
        _pendingRestoreSeekMs = -1;
      }
      _handle.play();
      _showOsd('Phát', icon: Icons.play_arrow_rounded);
    } else if (_playlist.isNotEmpty) {
      final idx = _snapshot.playlistIndex >= 0 ? _snapshot.playlistIndex : 0;
      _handle.playlistPlayIndex(idx);
    } else if (_recentMedia.isNotEmpty) {
      playRecent(_recentMedia.first);
    }
    _syncAfterMutation();
  }

  @override
  void stopPlayback() {
    _resumePositionMs = 0;
    _pendingRestoreSeekMs = -1;
    _abStartMs = null;
    _abEndMs = null;
    _handle.stop();
    _showOsd('Đã dừng hẳn', icon: Icons.stop_rounded);
    _syncAfterMutation();
  }

  @override
  void seekRelativeMs(int deltaMs) {
    if (_snapshot.durationMs <= 0 && !_snapshot.state.isActiveSession) return;
    final current = _snapshot.timeMs;
    final maxDur =
        _snapshot.durationMs > 0 ? _snapshot.durationMs : current + 600000;
    final target = (current + deltaMs).clamp(0, maxDur);
    _resumePositionMs = target;
    _handle.seekTimeMs(target);
    final sign = deltaMs >= 0 ? '+' : '-';
    final sec = (deltaMs.abs() / 1000).round();
    _showOsd(
      'Tua $sign${sec}s',
      subtitle: '${formatDurationMs(target)} / ${formatDurationMs(_snapshot.durationMs)}',
      icon: deltaMs >= 0
          ? Icons.forward_10_rounded
          : Icons.replay_10_rounded,
      progress: _snapshot.durationMs > 0
          ? (target / _snapshot.durationMs).clamp(0.0, 1.0)
          : null,
    );
    _syncAfterMutation();
  }

  @override
  void seekAbsoluteMs(int targetMs) {
    final maxDur = _snapshot.durationMs > 0 ? _snapshot.durationMs : targetMs;
    final clamped = targetMs.clamp(0, maxDur);
    _resumePositionMs = clamped;
    _handle.seekTimeMs(clamped);
    _syncAfterMutation();
  }

  @override
  void seekNormalized(double ratio) {
    final clamped = ratio.clamp(0.0, 1.0);
    if (_snapshot.durationMs > 0) {
      final targetMs = (_snapshot.durationMs * clamped).round();
      _resumePositionMs = targetMs;
      _handle.seekTimeMs(targetMs);
    } else {
      _handle.seekPosition(clamped);
    }
    _syncAfterMutation();
  }

  @override
  void beginScrubbing() {
    _isScrubbing = true;
  }

  @override
  void endScrubbing(double ratio) {
    _isScrubbing = false;
    seekNormalized(ratio);
  }

  @override
  void setVolume(int vol) {
    final clamped = vol.clamp(0, 200);
    _handle.setVolume(clamped);
    if (clamped > 0 && _snapshot.isMuted) {
      _handle.setMute(false);
    }
    _showOsd(
      'Âm lượng $clamped%',
      icon: clamped == 0
          ? Icons.volume_off_rounded
          : clamped < 70
              ? Icons.volume_down_rounded
              : Icons.volume_up_rounded,
      progress: (clamped / 100.0).clamp(0.0, 1.0),
    );
    _syncAfterMutation();
  }

  @override
  void adjustVolume(int delta) {
    setVolume(_snapshot.volume + delta);
  }

  @override
  void toggleMute() {
    final nextMuted = !_snapshot.isMuted;
    _handle.setMute(nextMuted);
    _showOsd(
      nextMuted ? 'Đã tắt tiếng' : 'Bật tiếng (${_snapshot.volume}%)',
      icon: nextMuted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
    );
    _syncAfterMutation();
  }

  @override
  void setRate(double rate) {
    final clamped = rate.clamp(0.25, 4.0);
    _handle.setRate(clamped);
    _showOsd(
      'Tốc độ ${clamped.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')}x',
      icon: Icons.speed_rounded,
    );
    _syncAfterMutation();
  }

  @override
  void nextTrack() {
    _resumePositionMs = 0;
    _abStartMs = null;
    _abEndMs = null;
    _handle.playlistNext();
    _syncAfterMutation();
  }

  @override
  void prevTrack() {
    _resumePositionMs = 0;
    _abStartMs = null;
    _abEndMs = null;
    _handle.playlistPrev();
    _syncAfterMutation();
  }

  @override
  void cycleRepeatMode() {
    final next = _snapshot.repeatMode.next;
    _handle.playlistSetRepeat(next);
    _showOsd('Chế độ lặp: ${next.label}', icon: Icons.repeat_rounded);
    _syncAfterMutation();
  }

  @override
  void toggleShuffle() {
    final next = !_snapshot.shuffle;
    _handle.playlistSetShuffle(next);
    _showOsd(
      next ? 'Bật phát ngẫu nhiên' : 'Tắt phát ngẫu nhiên',
      icon: Icons.shuffle_rounded,
    );
    _syncAfterMutation();
  }

  @override
  void toggleDisplayMode(DisplayMode mode) {
    final target = (_displayMode == mode) ? DisplayMode.normal : mode;
    _applyDisplayMode(target);
  }

  @override
  void exitFullscreenOrMini() {
    if (_displayMode != DisplayMode.normal) {
      _applyDisplayMode(DisplayMode.normal);
    } else if (_isQuickSettingsOpen) {
      _isQuickSettingsOpen = false;
      notifyListeners();
    }
  }

  void _applyDisplayMode(DisplayMode target) {
    final previous = _displayMode;
    _displayMode = target;

    if (target == DisplayMode.fullscreen) {
      _isPlaylistOpen = false;
      _isQuickSettingsOpen = false;
      if (autoAttachHost) {
        unawaited(_host.setFullscreen(true));
      }
      _scheduleHudAutoHide();
    } else {
      if (previous == DisplayMode.fullscreen && autoAttachHost) {
        unawaited(_host.setFullscreen(false));
      }
      _hudTimer?.cancel();
      _isHudVisible = true;

      if (target == DisplayMode.mini) {
        _isPlaylistOpen = false;
        _isQuickSettingsOpen = false;
        _isAlwaysOnTop = true;
        if (autoAttachHost) {
          unawaited(_host.setAlwaysOnTop(true));
          unawaited(_host.setWindowBounds(
            width: 440,
            height: 270,
            minWidth: 360,
            minHeight: 220,
          ));
        }
      } else if (previous == DisplayMode.mini) {
        _isAlwaysOnTop = false;
        if (autoAttachHost) {
          unawaited(_host.setAlwaysOnTop(false));
          unawaited(_host.setWindowBounds(
            width: 1280,
            height: 740,
            minWidth: 640,
            minHeight: 420,
          ));
        }
      }

      if (target == DisplayMode.theater) {
        _isPlaylistOpen = false;
      } else if (target == DisplayMode.normal && previous == DisplayMode.theater) {
        _isPlaylistOpen = true;
      }
    }

    final label = switch (target) {
      DisplayMode.normal => 'Chế độ chuẩn',
      DisplayMode.theater => 'Chế độ Rạp chiếu',
      DisplayMode.fullscreen => 'Toàn màn hình',
      DisplayMode.mini => 'Cửa sổ Mini (PiP)',
    };
    _showOsd(label, icon: Icons.aspect_ratio_rounded);
    notifyListeners();
  }

  @override
  void togglePlaylist() {
    _isPlaylistOpen = !_isPlaylistOpen;
    notifyListeners();
  }

  @override
  void setQuickSettingsOpen(bool open) {
    _isQuickSettingsOpen = open;
    if (open) {
      _tracks = _handle.getTracks();
      _hudTimer?.cancel();
      _isHudVisible = true;
    } else {
      _scheduleHudAutoHide();
    }
    notifyListeners();
  }

  @override
  void toggleAlwaysOnTop() {
    _isAlwaysOnTop = !_isAlwaysOnTop;
    if (autoAttachHost) {
      unawaited(_host.setAlwaysOnTop(_isAlwaysOnTop));
    }
    _showOsd(
      _isAlwaysOnTop ? 'Đã ghim luôn nổi' : 'Bỏ ghim cửa sổ',
      icon: Icons.push_pin_rounded,
    );
    notifyListeners();
  }

  @override
  void toggleRemainingTime() {
    _showRemainingTime = !_showRemainingTime;
    notifyListeners();
  }

  @override
  void setAspectRatio(String ratio) {
    _selectedAspectRatio = ratio;
    _handle.setAspectRatio(ratio);
    _showOsd(
      'Tỷ lệ khung hình',
      subtitle: ratio.isEmpty ? 'Mặc định (Tự động)' : ratio,
      icon: Icons.crop_free_rounded,
    );
    notifyListeners();
  }

  @override
  void setEqualizerPreset(int presetIdx) {
    _selectedEqPreset = presetIdx;
    _handle.setEqualizerPreset(presetIdx);
    _showOsd(
      presetIdx < 0 ? 'Bộ cân bằng: Tắt' : 'Bộ cân bằng: Preset #$presetIdx',
      icon: Icons.graphic_eq_rounded,
    );
    notifyListeners();
  }

  @override
  void updateVideoAdjust({
    bool? enabled,
    double? brightness,
    double? contrast,
    double? saturation,
    double? gamma,
  }) {
    _isAdjustEnabled = enabled ?? _isAdjustEnabled;
    _brightness = brightness ?? _brightness;
    _contrast = contrast ?? _contrast;
    _saturation = saturation ?? _saturation;
    _gamma = gamma ?? _gamma;
    _handle.setVideoAdjust(
      enabled: _isAdjustEnabled,
      contrast: _contrast,
      brightness: _brightness,
      saturation: _saturation,
      gamma: _gamma,
    );
    notifyListeners();
  }

  @override
  void resetVideoAdjust() {
    _isAdjustEnabled = false;
    _brightness = 1.0;
    _contrast = 1.0;
    _saturation = 1.0;
    _gamma = 1.0;
    _handle.setVideoAdjust(
      enabled: false,
      contrast: 1.0,
      brightness: 1.0,
      saturation: 1.0,
      gamma: 1.0,
    );
    _showOsd('Đặt lại màu sắc gốc', icon: Icons.tune_rounded);
    notifyListeners();
  }

  @override
  void selectAudioTrack(int trackId) {
    _selectedAudioTrackId = trackId;
    _handle.setAudioTrack(trackId);
    _showOsd('Đổi kênh âm thanh #$trackId', icon: Icons.audiotrack_rounded);
    notifyListeners();
  }

  @override
  void selectSpuTrack(int trackId) {
    _selectedSpuTrackId = trackId;
    _handle.setSpuTrack(trackId);
    _showOsd(
      trackId < 0 ? 'Tắt phụ đề' : 'Chọn phụ đề #$trackId',
      icon: Icons.subtitles_rounded,
    );
    notifyListeners();
  }

  @override
  void adjustSubtitleDelay(int deltaMs) {
    final target = _snapshot.subtitleDelayMs + deltaMs;
    _handle.setSubtitleDelayMs(target);
    _showOsd(
      'Độ trễ phụ đề: ${target >= 0 ? '+' : ''}${target}ms',
      icon: Icons.timer_rounded,
    );
    _syncAfterMutation();
  }

  @override
  void cycleAbRepeat() {
    if (!_snapshot.state.isActiveSession) return;
    if (_abStartMs == null) {
      _abStartMs = _snapshot.timeMs;
      _abEndMs = null;
      _showOsd(
        'Đánh dấu điểm A',
        subtitle: formatDurationMs(_abStartMs!),
        icon: Icons.repeat_one_on_rounded,
      );
    } else if (_abEndMs == null) {
      final candidate = _snapshot.timeMs;
      if (candidate > _abStartMs! + 400) {
        _abEndMs = candidate;
        _showOsd(
          'Vòng lặp A ↔ B đang bật',
          subtitle:
              '${formatDurationMs(_abStartMs!)} → ${formatDurationMs(_abEndMs!)}',
          icon: Icons.repeat_on_rounded,
        );
      } else {
        _abStartMs = null;
        _abEndMs = null;
        _showOsd('Hủy lặp A-B', icon: Icons.repeat_rounded);
      }
    } else {
      _abStartMs = null;
      _abEndMs = null;
      _showOsd('Đã tắt lặp A-B', icon: Icons.repeat_rounded);
    }
    notifyListeners();
  }

  @override
  Future<void> pickAndOpenMedia() async {
    final files = await _host.pickFiles(
      title: 'Mở Video / Âm thanh',
      filterName: 'Media Files',
      filterSpec:
          '*.mp4;*.mkv;*.avi;*.mov;*.webm;*.flv;*.wmv;*.mp3;*.flac;*.wav;*.m4a;*.ogg',
      allowMultiple: true,
    );
    if (files.isNotEmpty) {
      openPaths(files, playFirst: true);
    }
  }

  @override
  Future<void> pickAndAddPlaylistFiles() async {
    final files = await _host.pickFiles(
      title: 'Thêm vào Danh sách phát',
      filterName: 'Media Files',
      filterSpec:
          '*.mp4;*.mkv;*.avi;*.mov;*.webm;*.flv;*.wmv;*.mp3;*.flac;*.wav;*.m4a;*.ogg',
      allowMultiple: true,
    );
    if (files.isNotEmpty) {
      openPaths(files, playFirst: !_snapshot.state.isActiveSession);
    }
  }

  @override
  Future<void> pickAndLoadM3u() async {
    final files = await _host.pickFiles(
      title: 'Mở Danh sách M3U / M3U8',
      filterName: 'Playlist Files',
      filterSpec: '*.m3u;*.m3u8',
      allowMultiple: false,
    );
    if (files.isNotEmpty) {
      openPaths(files, playFirst: true);
    }
  }

  @override
  Future<void> savePlaylistM3u() async {
    final outPath = await _host.saveFile(
      title: 'Lưu Danh sách phát M3U8',
      defaultName: 'miplayer_playlist.m3u8',
      filterName: 'M3U8 Playlist (*.m3u8)',
      filterSpec: '*.m3u8',
    );
    if (outPath != null && outPath.isNotEmpty) {
      final finalPath =
          outPath.toLowerCase().endsWith('.m3u') ||
                  outPath.toLowerCase().endsWith('.m3u8')
              ? outPath
              : '$outPath.m3u8';
      _handle.playlistSaveM3u(finalPath);
      _showOsd(
        'Đã lưu danh sách phát',
        subtitle: File(finalPath).uri.pathSegments.lastOrNull ?? finalPath,
        icon: Icons.save_alt_rounded,
      );
    }
  }

  @override
  Future<void> pickAndLoadSubtitle() async {
    final files = await _host.pickFiles(
      title: 'Nạp file Phụ đề (.srt, .ass, .vtt)',
      filterName: 'Subtitle Files',
      filterSpec: '*.srt;*.ass;*.ssa;*.vtt',
      allowMultiple: false,
    );
    if (files.isNotEmpty) {
      openPaths(files, playFirst: false);
    }
  }

  @override
  Future<void> captureSnapshot() async {
    if (!_snapshot.state.isActiveSession) return;
    final picturesDir =
        Platform.environment['USERPROFILE'] ?? Directory.current.path;
    final outDir = Directory('$picturesDir${Platform.pathSeparator}Pictures');
    if (!outDir.existsSync()) {
      outDir.createSync(recursive: true);
    }
    final ts = DateTime.now().millisecondsSinceEpoch;
    final filePath =
        '${outDir.path}${Platform.pathSeparator}MiPlayer_$ts.png';
    _handle.takeSnapshot(filePath);
    _showOsd(
      'Đã chụp ảnh màn hình',
      subtitle: filePath,
      icon: Icons.camera_alt_rounded,
    );
  }

  @override
  Future<void> startWindowDrag() => _host.startDrag();

  @override
  Future<void> minimizeWindow() => _host.minimize();

  @override
  Future<void> toggleMaximizeWindow() => _host.toggleMaximize();

  @override
  Future<void> closeApplication() async {
    dispose();
    await _host.closeWindow();
  }

  void _syncAfterMutation() {
    _snapshot = _handle.tickAndSnapshot();
    _playlist = _handle.getPlaylist(activeIndex: _snapshot.playlistIndex);
    _recentMedia = _handle.getRecentMedia();
    notifyListeners();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _osdTimer?.cancel();
    _hudTimer?.cancel();
    _singleTapTimer?.cancel();
    if (autoAttachHost) {
      unawaited(_host.detachVideoController());
    }
    _handle.dispose();
    super.dispose();
  }
}
