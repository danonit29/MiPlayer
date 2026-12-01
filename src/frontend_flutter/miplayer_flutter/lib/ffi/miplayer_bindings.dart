import 'dart:ffi' as ffi;
import 'package:ffi/ffi.dart';

/// Matches Rust `#[repr(C)] pub struct MiPlayerSnapshot` (88 bytes on x64).
final class MiPlayerSnapshotStruct extends ffi.Struct {
  @ffi.Uint8()
  external int state;

  @ffi.Uint8()
  external int isMuted;

  @ffi.Uint8()
  external int isSeekable;

  @ffi.Uint8()
  external int hasVideo;

  @ffi.Int32()
  external int volume;

  @ffi.Float()
  external double rate;

  @ffi.Float()
  external double position;

  @ffi.Float()
  external double bufferingPct;

  @ffi.Int64()
  external int timeMs;

  @ffi.Int64()
  external int durationMs;

  @ffi.Uint32()
  external int videoWidth;

  @ffi.Uint32()
  external int videoHeight;

  @ffi.Int64()
  external int subtitleDelayMs;

  @ffi.Int64()
  external int audioDelayMs;

  @ffi.Int32()
  external int playlistIndex;

  @ffi.Int32()
  external int playlistCount;

  @ffi.Uint8()
  external int repeatMode;

  @ffi.Uint8()
  external int shuffle;

  @ffi.Int32()
  external int spuCount;

  @ffi.Int32()
  external int audioTrackCount;
}

typedef CreateNativeFn = ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>);
typedef CreateDartFn = ffi.Pointer<ffi.Void> Function(ffi.Pointer<Utf8>);

typedef DestroyNativeFn = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef StringFreeNativeFn = ffi.Void Function(ffi.Pointer<Utf8>);
typedef StringFreeDartFn = void Function(ffi.Pointer<Utf8>);

typedef HandleOnlyNativeFn = ffi.Int32 Function(ffi.Pointer<ffi.Void>);
typedef HandleOnlyDartFn = int Function(ffi.Pointer<ffi.Void>);

typedef GetStringNativeFn = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);
typedef GetStringDartFn = ffi.Pointer<Utf8> Function(ffi.Pointer<ffi.Void>);

typedef SetIntNativeFn = ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Int32);
typedef SetIntDartFn = int Function(ffi.Pointer<ffi.Void>, int);

typedef SetInt64NativeFn = ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Int64);
typedef SetInt64DartFn = int Function(ffi.Pointer<ffi.Void>, int);

typedef SetFloatNativeFn = ffi.Int32 Function(ffi.Pointer<ffi.Void>, ffi.Float);
typedef SetFloatDartFn = int Function(ffi.Pointer<ffi.Void>, double);

typedef SetStrNativeFn = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);
typedef SetStrDartFn = int Function(ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>);

typedef OpenUriNativeFn = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Int32);
typedef OpenUriDartFn = int Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, int);

typedef PlaylistAddNativeFn = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);
typedef PlaylistAddDartFn = int Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<Utf8>, ffi.Pointer<Utf8>);

typedef GetSnapshotNativeFn = ffi.Int32 Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MiPlayerSnapshotStruct>);
typedef GetSnapshotDartFn = int Function(
    ffi.Pointer<ffi.Void>, ffi.Pointer<MiPlayerSnapshotStruct>);

typedef SetVideoAdjustNativeFn = ffi.Int32 Function(
  ffi.Pointer<ffi.Void>,
  ffi.Int32,
  ffi.Float,
  ffi.Float,
  ffi.Float,
  ffi.Float,
);
typedef SetVideoAdjustDartFn = int Function(
  ffi.Pointer<ffi.Void>,
  int,
  double,
  double,
  double,
  double,
);

/// Low-level C ABI function lookup table for `miplayer_core.dll`.
class MiPlayerBindings {
  MiPlayerBindings(this.lib)
      : create = lib.lookupFunction<CreateNativeFn, CreateDartFn>('miplayer_create'),
        destroyPtr = lib.lookup<ffi.NativeFunction<DestroyNativeFn>>(
            'miplayer_destroy'),
        stringFree = lib.lookupFunction<StringFreeNativeFn, StringFreeDartFn>(
            'miplayer_string_free'),
        isEngineReady = lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>(
            'miplayer_is_engine_ready'),
        getEngineVersion = lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
            'miplayer_get_engine_version'),
        getLastError = lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
            'miplayer_get_last_error'),
        openUri = lib.lookupFunction<OpenUriNativeFn, OpenUriDartFn>(
            'miplayer_open_uri'),
        play =
            lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>('miplayer_play'),
        pause =
            lib.lookupFunction<SetIntNativeFn, SetIntDartFn>('miplayer_pause'),
        togglePlayPause =
            lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>(
                'miplayer_toggle_play_pause'),
        stop =
            lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>('miplayer_stop'),
        seekTimeMs = lib.lookupFunction<SetInt64NativeFn, SetInt64DartFn>(
            'miplayer_seek_time_ms'),
        seekPosition = lib.lookupFunction<SetFloatNativeFn, SetFloatDartFn>(
            'miplayer_seek_position'),
        setVolume = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_set_volume'),
        setMute =
            lib.lookupFunction<SetIntNativeFn, SetIntDartFn>('miplayer_set_mute'),
        setRate =
            lib.lookupFunction<SetFloatNativeFn, SetFloatDartFn>('miplayer_set_rate'),
        setAspectRatio = lib.lookupFunction<SetStrNativeFn, SetStrDartFn>(
            'miplayer_set_aspect_ratio'),
        loadSubtitleFile = lib.lookupFunction<SetStrNativeFn, SetStrDartFn>(
            'miplayer_load_subtitle_file'),
        setSubtitleDelayMs = lib.lookupFunction<SetInt64NativeFn, SetInt64DartFn>(
            'miplayer_set_subtitle_delay_ms'),
        getActiveSubtitleText =
            lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
                'miplayer_get_active_subtitle_text'),
        setEqualizerPreset = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_set_equalizer_preset'),
        takeSnapshot = lib.lookupFunction<SetStrNativeFn, SetStrDartFn>(
            'miplayer_take_snapshot'),
        tick =
            lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>('miplayer_tick'),
        getSnapshot = lib.lookupFunction<GetSnapshotNativeFn, GetSnapshotDartFn>(
            'miplayer_get_snapshot'),
        playlistAdd = lib.lookupFunction<PlaylistAddNativeFn, PlaylistAddDartFn>(
            'miplayer_playlist_add'),
        playlistLoadM3u = lib.lookupFunction<SetStrNativeFn, SetStrDartFn>(
            'miplayer_playlist_load_m3u'),
        playlistSaveM3u = lib.lookupFunction<SetStrNativeFn, SetStrDartFn>(
            'miplayer_playlist_save_m3u'),
        playlistRemove = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_playlist_remove'),
        playlistClear = lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>(
            'miplayer_playlist_clear'),
        playlistPlayIndex = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_playlist_play_index'),
        playlistNext = lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>(
            'miplayer_playlist_next'),
        playlistPrev = lib.lookupFunction<HandleOnlyNativeFn, HandleOnlyDartFn>(
            'miplayer_playlist_prev'),
        playlistSetRepeat = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_playlist_set_repeat'),
        playlistSetShuffle = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_playlist_set_shuffle'),
        playlistGetJson = lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
            'miplayer_playlist_get_json'),
        getRecentJson = lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
            'miplayer_get_recent_json'),
        getTracksJson = lib.lookupFunction<GetStringNativeFn, GetStringDartFn>(
            'miplayer_get_tracks_json'),
        setAudioTrack = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_set_audio_track'),
        setSpuTrack = lib.lookupFunction<SetIntNativeFn, SetIntDartFn>(
            'miplayer_set_spu_track'),
        setVideoAdjust =
            lib.lookupFunction<SetVideoAdjustNativeFn, SetVideoAdjustDartFn>(
                'miplayer_set_video_adjust');

  final ffi.DynamicLibrary lib;
  final CreateDartFn create;
  final ffi.Pointer<ffi.NativeFunction<DestroyNativeFn>> destroyPtr;
  final StringFreeDartFn stringFree;
  final HandleOnlyDartFn isEngineReady;
  final GetStringDartFn getEngineVersion;
  final GetStringDartFn getLastError;
  final OpenUriDartFn openUri;
  final HandleOnlyDartFn play;
  final SetIntDartFn pause;
  final HandleOnlyDartFn togglePlayPause;
  final HandleOnlyDartFn stop;
  final SetInt64DartFn seekTimeMs;
  final SetFloatDartFn seekPosition;
  final SetIntDartFn setVolume;
  final SetIntDartFn setMute;
  final SetFloatDartFn setRate;
  final SetStrDartFn setAspectRatio;
  final SetStrDartFn loadSubtitleFile;
  final SetInt64DartFn setSubtitleDelayMs;
  final GetStringDartFn getActiveSubtitleText;
  final SetIntDartFn setEqualizerPreset;
  final SetStrDartFn takeSnapshot;
  final HandleOnlyDartFn tick;
  final GetSnapshotDartFn getSnapshot;
  final PlaylistAddDartFn playlistAdd;
  final SetStrDartFn playlistLoadM3u;
  final SetStrDartFn playlistSaveM3u;
  final SetIntDartFn playlistRemove;
  final HandleOnlyDartFn playlistClear;
  final SetIntDartFn playlistPlayIndex;
  final HandleOnlyDartFn playlistNext;
  final HandleOnlyDartFn playlistPrev;
  final SetIntDartFn playlistSetRepeat;
  final SetIntDartFn playlistSetShuffle;
  final GetStringDartFn playlistGetJson;
  final GetStringDartFn getRecentJson;
  final GetStringDartFn getTracksJson;
  final SetIntDartFn setAudioTrack;
  final SetIntDartFn setSpuTrack;
  final SetVideoAdjustDartFn setVideoAdjust;
}
