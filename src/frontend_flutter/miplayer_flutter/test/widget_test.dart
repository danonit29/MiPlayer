import 'dart:ffi' as ffi;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show ConstrainedBox;
import 'package:flutter_test/flutter_test.dart';
import 'package:miplayer_flutter/controllers/player_controller.dart';
import 'package:miplayer_flutter/ffi/miplayer_bindings.dart';
import 'package:miplayer_flutter/ffi/miplayer_handle.dart';
import 'package:miplayer_flutter/main.dart';
import 'package:miplayer_flutter/models/player_models.dart';
import 'package:miplayer_flutter/theme/mi_theme.dart';

class FakePlayerController extends PlayerControllerBase {
  PlayerSnapshot _snapshot = PlayerSnapshot.empty;
  List<PlaylistItem> _playlist = const [
    PlaylistItem(
      id: 1,
      uri: 'C:/video/sample_one.mp4',
      title: 'sample_one.mp4',
      durationMs: 185000,
      isActive: true,
    ),
    PlaylistItem(
      id: 2,
      uri: 'C:/video/sample_two.mkv',
      title: 'sample_two.mkv',
      durationMs: 320000,
      isActive: false,
    ),
  ];
  final List<RecentMediaItem> _recent = const [
    RecentMediaItem(
      uri: 'C:/video/sample_one.mp4',
      title: 'sample_one.mp4',
      lastPositionMs: 42000,
      durationMs: 185000,
    ),
  ];

  bool _isPlaylistOpen = true;
  bool _isQuickSettingsOpen = false;
  bool _isAlwaysOnTop = false;
  bool _showRemaining = false;
  DisplayMode _mode = DisplayMode.normal;
  String _search = '';
  PlaylistSortMode _sort = PlaylistSortMode.manual;
  int _lastSeekDelta = 0;
  int _lastVolDelta = 0;
  int _volume = 100;
  int _pauseCount = 0;
  int _resumeCount = 0;
  int _stopCount = 0;
  double _rate = 1.0;
  bool _isHudVisible = true;
  final Map<String, Rect> _occluders = {};

  @override
  PlayerSnapshot get snapshot => _snapshot;
  @override
  List<PlaylistItem> get playlist => _playlist;
  @override
  List<PlaylistItem> get filteredPlaylist => _playlist
      .where((i) => i.title.toLowerCase().contains(_search.toLowerCase()))
      .toList();
  @override
  List<RecentMediaItem> get recentMedia => _recent;
  @override
  MediaTracks get tracks => const MediaTracks();
  @override
  int get textureId => -1;
  @override
  bool get engineReady => true;
  @override
  String get engineVersion => '3.0.18-test';
  @override
  String get statusError => '';
  @override
  String get currentTitle =>
      _snapshot.state == PlaybackState.idle ? 'MiPlayer' : 'sample_one.mp4';
  @override
  String get currentUri => 'C:/video/sample_one.mp4';
  @override
  String get liveSubtitleText => '';
  @override
  String get searchQuery => _search;
  @override
  PlaylistSortMode get sortMode => _sort;
  @override
  DisplayMode get displayMode => _mode;
  @override
  bool get isPlaylistOpen => _isPlaylistOpen;
  @override
  bool get isQuickSettingsOpen => _isQuickSettingsOpen;
  @override
  bool get isAlwaysOnTop => _isAlwaysOnTop;
  @override
  bool get isHudVisible => _isHudVisible;
  @override
  bool get showRemainingTime => _showRemaining;
  @override
  bool get isAdjustEnabled => false;
  @override
  double get brightness => 1.0;
  @override
  double get contrast => 1.0;
  @override
  double get saturation => 1.0;
  @override
  double get gamma => 1.0;
  @override
  String get selectedAspectRatio => '';
  @override
  int get selectedEqPreset => -1;
  @override
  int get selectedAudioTrackId => -1;
  @override
  int get selectedSpuTrackId => -1;
  @override
  int? get abStartMs => null;
  @override
  int? get abEndMs => null;
  @override
  OsdPayload? get activeOsd => null;
  @override
  bool get hasActiveMedia => _snapshot.state.isActiveSession;

  void setPlayingAt(int ms, {int duration = 185000}) {
    _snapshot = PlayerSnapshot(
      state: PlaybackState.playing,
      isMuted: false,
      isSeekable: true,
      hasVideo: true,
      volume: _volume,
      rate: _rate,
      position: duration > 0 ? ms / duration : 0.0,
      bufferingPct: 100,
      timeMs: ms,
      durationMs: duration,
      videoWidth: 1280,
      videoHeight: 720,
      subtitleDelayMs: 0,
      audioDelayMs: 0,
      playlistIndex: 0,
      playlistCount: _playlist.length,
      repeatMode: MiRepeatMode.none,
      shuffle: false,
      spuCount: 0,
      audioTrackCount: 1,
    );
    notifyListeners();
  }

  @override
  void togglePlayPause() {
    if (_snapshot.state == PlaybackState.playing) {
      _pauseCount++;
      _snapshot = PlayerSnapshot(
        state: PlaybackState.paused,
        isMuted: _snapshot.isMuted,
        isSeekable: true,
        hasVideo: true,
        volume: _snapshot.volume,
        rate: _snapshot.rate,
        position: _snapshot.position,
        bufferingPct: 100,
        timeMs: _snapshot.timeMs,
        durationMs: _snapshot.durationMs,
        videoWidth: 1280,
        videoHeight: 720,
        subtitleDelayMs: 0,
        audioDelayMs: 0,
        playlistIndex: 0,
        playlistCount: _playlist.length,
        repeatMode: MiRepeatMode.none,
        shuffle: false,
        spuCount: 0,
        audioTrackCount: 1,
      );
    } else if (_snapshot.state == PlaybackState.paused) {
      _resumeCount++;
      setPlayingAt(_snapshot.timeMs, duration: _snapshot.durationMs);
    }
    notifyListeners();
  }

  @override
  void stopPlayback() {
    _stopCount++;
    _snapshot = PlayerSnapshot.empty;
    notifyListeners();
  }

  @override
  void seekRelativeMs(int deltaMs) {
    _lastSeekDelta = deltaMs;
    final next = (_snapshot.timeMs + deltaMs).clamp(0, _snapshot.durationMs);
    setPlayingAt(next, duration: _snapshot.durationMs);
  }

  @override
  void seekAbsoluteMs(int targetMs) => setPlayingAt(targetMs);
  @override
  void seekNormalized(double ratio) =>
      setPlayingAt((_snapshot.durationMs * ratio).round());
  @override
  void beginScrubbing() {}
  @override
  void endScrubbing(double ratio) => seekNormalized(ratio);
  @override
  void setVolume(int vol) {
    _volume = vol.clamp(0, 200);
    setPlayingAt(_snapshot.timeMs, duration: _snapshot.durationMs);
  }

  @override
  void adjustVolume(int delta) {
    _lastVolDelta = delta;
    setVolume(_volume + delta);
  }
  @override
  void toggleMute() {}
  @override
  void setRate(double rate) {
    _rate = rate;
    notifyListeners();
  }
  @override
  void nextTrack() {}
  @override
  void prevTrack() {}
  @override
  void cycleRepeatMode() {}
  @override
  void toggleShuffle() {}
  @override
  void toggleDisplayMode(DisplayMode mode) {
    _mode = (_mode == mode) ? DisplayMode.normal : mode;
    notifyListeners();
  }

  @override
  void exitFullscreenOrMini() {
    _mode = DisplayMode.normal;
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
    notifyListeners();
  }

  @override
  void toggleAlwaysOnTop() {
    _isAlwaysOnTop = !_isAlwaysOnTop;
    notifyListeners();
  }

  @override
  void toggleRemainingTime() {
    _showRemaining = !_showRemaining;
    notifyListeners();
  }

  @override
  void notifyPointerActivity() {
    _isHudVisible = true;
    notifyListeners();
  }

  @override
  void notifyMouseExitedViewport() {
    if (_mode == DisplayMode.fullscreen) {
      _isHudVisible = false;
      notifyListeners();
    }
  }

  @override
  void setControlsHovered(bool hovered) {}
  @override
  void setModalOverlayOpen(bool open) {}
  @override
  void setGlobalOccluder(String id, Rect globalRect) {
    _occluders[id] = globalRect;
  }

  @override
  void clearGlobalOccluder(String id) {
    _occluders.remove(id);
  }

  @override
  void syncVideoViewport(Rect stageRect, List<Rect> overlayRects) {}
  @override
  void openPaths(List<String> paths, {bool playFirst = true}) {}
  @override
  void openUrl(String url) {}
  @override
  void playRecent(RecentMediaItem item) =>
      setPlayingAt(item.lastPositionMs, duration: item.durationMs);
  @override
  void playPlaylistIndex(int rawIndex) => setPlayingAt(0);
  @override
  void removePlaylistIndex(int rawIndex) {
    _playlist = List.from(_playlist)..removeAt(rawIndex);
    notifyListeners();
  }

  @override
  void clearPlaylist() {
    _playlist = const [];
    notifyListeners();
  }

  @override
  void setSearchQuery(String q) {
    _search = q;
    notifyListeners();
  }

  @override
  void setSortMode(PlaylistSortMode mode) {
    _sort = mode;
    notifyListeners();
  }

  @override
  void setAspectRatio(String ratio) {}
  @override
  void setEqualizerPreset(int presetIdx) {}
  @override
  void updateVideoAdjust({
    bool? enabled,
    double? brightness,
    double? contrast,
    double? saturation,
    double? gamma,
  }) {}
  @override
  void resetVideoAdjust() {}
  @override
  void selectAudioTrack(int trackId) {}
  @override
  void selectSpuTrack(int trackId) {}
  @override
  void adjustSubtitleDelay(int deltaMs) {}
  @override
  void cycleAbRepeat() {}
  @override
  Future<void> pickAndOpenMedia() async {}
  @override
  Future<void> pickAndAddPlaylistFiles() async {}
  @override
  Future<void> pickAndLoadM3u() async {}
  @override
  Future<void> savePlaylistM3u() async {}
  @override
  Future<void> pickAndLoadSubtitle() async {}
  @override
  Future<void> captureSnapshot() async {}
  @override
  Future<void> startWindowDrag() async {}
  @override
  Future<void> minimizeWindow() async {}
  @override
  Future<void> toggleMaximizeWindow() async {}
  @override
  Future<void> closeApplication() async {}
}

void main() {
  test('MiPlayerSnapshotStruct matches Rust #[repr(C)] 88-byte ABI layout', () {
    expect(ffi.sizeOf<MiPlayerSnapshotStruct>(), 88);
  });

  test('formatDurationMs formats seconds and hours cleanly', () {
    expect(formatDurationMs(0), '00:00');
    expect(formatDurationMs(65000), '01:05');
    expect(formatDurationMs(3661000), '01:01:01');
  });

  test('Native MiPlayerHandle initializes and fetches snapshot cleanly', () {
    final handle = MiPlayerHandle.create();
    addTearDown(handle.dispose);

    final snap = handle.tickAndSnapshot();
    expect(snap.volume, greaterThanOrEqualTo(0));
    expect(handle.playlistAdd('https://example.com/demo.mp4', title: 'Demo'), 0);
    final list = handle.getPlaylist();
    expect(list.any((item) => item.title == 'Demo'), isTrue);
  });

  testWidgets('Welcome card renders unified logo and recent media cleanly',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakePlayerController();
    await tester.pumpWidget(MiPlayerApp(controller: fake));

    expect(find.text('MiPlayer'), findsAtLeastNWidgets(1));
    expect(find.text('Đã xem gần đây'), findsOneWidget);
    expect(find.text('Danh sách phát'), findsOneWidget);
    expect(find.text('sample_one.mp4'), findsAtLeastNWidgets(1));
  });

  testWidgets('ArrowLeft/ArrowRight seek and Pause->Resume preserves position',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakePlayerController()..setPlayingAt(60000);
    await tester.pumpWidget(MiPlayerApp(controller: fake));

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(fake._lastSeekDelta, 10000);
    expect(fake.snapshot.timeMs, 70000);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(fake._lastSeekDelta, -10000);
    expect(fake.snapshot.timeMs, 60000);

    // Pause then resume via Spacebar must keep 60000ms and never call stop()
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(fake.snapshot.state, PlaybackState.paused);
    expect(fake.snapshot.timeMs, 60000);

    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(fake.snapshot.state, PlaybackState.playing);
    expect(fake.snapshot.timeMs, 60000);
    expect(fake._stopCount, 0);
    expect(fake._pauseCount, 1);
    expect(fake._resumeCount, 1);
  });

  testWidgets('Compact & Quick Settings layouts render with zero overflow',
      (tester) async {
    tester.view.physicalSize = const Size(520, 420);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakePlayerController()..setPlayingAt(30000);
    fake.setQuickSettingsOpen(true);
    await tester.pumpWidget(MiPlayerApp(controller: fake));
    await tester.pump();

    expect(find.text('Cài đặt nhanh'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Anchored Speed menu registers and clears global occluder rect',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakePlayerController()..setPlayingAt(30000);
    await tester.pumpWidget(MiPlayerApp(controller: fake));

    await tester.tap(find.text('1x'));
    await tester.pump();
    await tester.pump();

    expect(find.text('1.5x'), findsOneWidget);
    expect(fake._occluders.containsKey('speed_menu'), isTrue);
    expect(fake._occluders['speed_menu']!.height, greaterThan(100));

    await tester.tap(find.text('1.5x'));
    await tester.pump();

    expect(fake._rate, 1.5);
    expect(fake._occluders.containsKey('speed_menu'), isFalse);
  });

  testWidgets(
      'Fullscreen renders compact floating dock and ArrowUp/Down adjusts volume',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 740);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final fake = FakePlayerController()..setPlayingAt(60000);
    fake.toggleDisplayMode(DisplayMode.fullscreen);
    await tester.pumpWidget(MiPlayerApp(controller: fake));
    await tester.pump();

    // Floating dock should be compact (<= 520px wide, <= 60px tall) and centered
    final dockFinder = find.byWidgetPredicate(
      (w) => w is ConstrainedBox && w.constraints.maxWidth == 520,
    );
    expect(dockFinder, findsOneWidget);
    final dockSize = tester.getSize(dockFinder);
    expect(dockSize.width, lessThanOrEqualTo(520));
    expect(dockSize.height, lessThanOrEqualTo(60));

    // ArrowUp / ArrowDown adjusts volume; ArrowLeft / ArrowRight seeks
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(fake._lastVolDelta, 5);
    expect(fake._volume, 105);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(fake._lastVolDelta, -5);
    expect(fake._volume, 100);

    // Hide HUD simulates YT auto-hide -> exit fullscreen button hidden visually
    fake.notifyMouseExitedViewport();
    await tester.pumpAndSettle();
    expect(fake.isHudVisible, isFalse);

    fake.notifyPointerActivity();
    await tester.pumpAndSettle();
    expect(fake.isHudVisible, isTrue);
  });
}
