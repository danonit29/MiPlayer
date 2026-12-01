import 'package:material_ui/material_ui.dart';

enum PlaybackState {
  idle,
  opening,
  buffering,
  playing,
  paused,
  stopped,
  ended,
  error;

  static PlaybackState fromCode(int code) {
    return switch (code) {
      1 => PlaybackState.opening,
      2 => PlaybackState.buffering,
      3 => PlaybackState.playing,
      4 => PlaybackState.paused,
      5 => PlaybackState.stopped,
      6 => PlaybackState.ended,
      7 => PlaybackState.error,
      _ => PlaybackState.idle,
    };
  }

  bool get isPlaying => this == PlaybackState.playing;
  bool get isPaused => this == PlaybackState.paused;
  bool get isActiveSession =>
      this == PlaybackState.opening ||
      this == PlaybackState.buffering ||
      this == PlaybackState.playing ||
      this == PlaybackState.paused;
}

enum MiRepeatMode {
  none(0, 'Không lặp'),
  one(1, 'Lặp 1 bài'),
  all(2, 'Lặp tất cả');

  const MiRepeatMode(this.code, this.label);
  final int code;
  final String label;

  static MiRepeatMode fromCode(int code) {
    return switch (code) {
      1 => MiRepeatMode.one,
      2 => MiRepeatMode.all,
      _ => MiRepeatMode.none,
    };
  }

  MiRepeatMode get next => switch (this) {
        MiRepeatMode.none => MiRepeatMode.all,
        MiRepeatMode.all => MiRepeatMode.one,
        MiRepeatMode.one => MiRepeatMode.none,
      };
}

enum DisplayMode {
  normal,
  theater,
  fullscreen,
  mini,
}

enum PlaylistSortMode {
  manual('Thứ tự gốc'),
  nameAsc('Tên A → Z'),
  nameDesc('Tên Z → A'),
  durationDesc('Thời lượng dài nhất');

  const PlaylistSortMode(this.label);
  final String label;
}

class PlayerSnapshot {
  const PlayerSnapshot({
    required this.state,
    required this.isMuted,
    required this.isSeekable,
    required this.hasVideo,
    required this.volume,
    required this.rate,
    required this.position,
    required this.bufferingPct,
    required this.timeMs,
    required this.durationMs,
    required this.videoWidth,
    required this.videoHeight,
    required this.subtitleDelayMs,
    required this.audioDelayMs,
    required this.playlistIndex,
    required this.playlistCount,
    required this.repeatMode,
    required this.shuffle,
    required this.spuCount,
    required this.audioTrackCount,
  });

  static const empty = PlayerSnapshot(
    state: PlaybackState.idle,
    isMuted: false,
    isSeekable: false,
    hasVideo: false,
    volume: 100,
    rate: 1.0,
    position: 0.0,
    bufferingPct: 0.0,
    timeMs: 0,
    durationMs: 0,
    videoWidth: 0,
    videoHeight: 0,
    subtitleDelayMs: 0,
    audioDelayMs: 0,
    playlistIndex: -1,
    playlistCount: 0,
    repeatMode: MiRepeatMode.none,
    shuffle: false,
    spuCount: 0,
    audioTrackCount: 0,
  );

  final PlaybackState state;
  final bool isMuted;
  final bool isSeekable;
  final bool hasVideo;
  final int volume;
  final double rate;
  final double position;
  final double bufferingPct;
  final int timeMs;
  final int durationMs;
  final int videoWidth;
  final int videoHeight;
  final int subtitleDelayMs;
  final int audioDelayMs;
  final int playlistIndex;
  final int playlistCount;
  final MiRepeatMode repeatMode;
  final bool shuffle;
  final int spuCount;
  final int audioTrackCount;
}

class PlaylistItem {
  const PlaylistItem({
    required this.id,
    required this.uri,
    required this.title,
    required this.durationMs,
    this.isActive = false,
  });

  factory PlaylistItem.fromJson(Map<String, dynamic> json) {
    return PlaylistItem(
      id: (json['id'] as num?)?.toInt() ?? 0,
      uri: (json['uri'] as String?) ?? '',
      title: (json['title'] as String?) ?? 'Untitled',
      durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
    );
  }

  final int id;
  final String uri;
  final String title;
  final int durationMs;
  final bool isActive;

  PlaylistItem copyWith({bool? isActive}) => PlaylistItem(
        id: id,
        uri: uri,
        title: title,
        durationMs: durationMs,
        isActive: isActive ?? this.isActive,
      );
}

class RecentMediaItem {
  const RecentMediaItem({
    required this.uri,
    required this.title,
    required this.lastPositionMs,
    required this.durationMs,
  });

  factory RecentMediaItem.fromJson(Map<String, dynamic> json) {
    return RecentMediaItem(
      uri: (json['uri'] as String?) ?? '',
      title: (json['title'] as String?) ?? '',
      lastPositionMs: (json['last_position_ms'] as num?)?.toInt() ?? 0,
      durationMs: (json['duration_ms'] as num?)?.toInt() ?? 0,
    );
  }

  final String uri;
  final String title;
  final int lastPositionMs;
  final int durationMs;
}

class TrackItem {
  const TrackItem({required this.id, required this.name});

  factory TrackItem.fromJson(Map<String, dynamic> json) {
    return TrackItem(
      id: (json['id'] as num?)?.toInt() ?? -1,
      name: (json['name'] as String?) ?? 'Track',
    );
  }

  final int id;
  final String name;
}

class MediaTracks {
  const MediaTracks({
    this.audioTracks = const [],
    this.subtitleTracks = const [],
  });

  factory MediaTracks.fromJson(Map<String, dynamic> json) {
    final audioList = (json['audio_tracks'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(TrackItem.fromJson)
        .toList();
    final subList = (json['subtitle_tracks'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(TrackItem.fromJson)
        .toList();
    return MediaTracks(audioTracks: audioList, subtitleTracks: subList);
  }

  final List<TrackItem> audioTracks;
  final List<TrackItem> subtitleTracks;
}

class OsdPayload {
  const OsdPayload({
    required this.title,
    this.subtitle,
    this.icon = Icons.info_outline_rounded,
    this.progress,
  });

  final String title;
  final String? subtitle;
  final IconData icon;
  final double? progress;
}
