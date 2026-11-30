using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;

namespace MiPlayer.UI.Interop;

/// <summary>
/// C-compatible snapshot returned by Rust Control Plane in a single lock-free call.
/// Memory layout must match #[repr(C)] MiPlayerSnapshot in src/rust/miplayer-core/src/state.rs.
/// </summary>
[StructLayout(LayoutKind.Sequential)]
public struct MiPlayerSnapshot
{
    public byte State;
    public byte IsMuted;
    public byte IsSeekable;
    public byte HasVideo;
    public int Volume;
    public float Rate;
    public float Position;
    public float BufferingPct;
    public long TimeMs;
    public long DurationMs;
    public uint VideoWidth;
    public uint VideoHeight;
    public long SubtitleDelayMs;
    public long AudioDelayMs;
    public int PlaylistIndex;
    public int PlaylistCount;
    public byte RepeatMode;
    public byte Shuffle;
    public int SpuCount;
    public int AudioTrackCount;
}

/// <summary>
/// SafeHandle wrapper ensuring deterministic disposal of the native Rust controller pointer.
/// </summary>
public sealed class SafeMiPlayerHandle : SafeHandleZeroOrMinusOneIsInvalid
{
    private SafeMiPlayerHandle() : base(ownsHandle: true) { }

    public SafeMiPlayerHandle(nint handle) : base(ownsHandle: true)
    {
        SetHandle(handle);
    }

    protected override bool ReleaseHandle()
    {
        if (!IsInvalid)
        {
            MiPlayerNative.Destroy(handle);
            SetHandle(nint.Zero);
        }
        return true;
    }
}

/// <summary>
/// .NET 10 source-generated LibraryImport P/Invoke bridge to Rust miplayer_core.dll.
/// </summary>
public static partial class MiPlayerNative
{
    private const string DllName = "miplayer_core";

    [LibraryImport(DllName, EntryPoint = "miplayer_create", StringMarshalling = StringMarshalling.Utf8)]
    public static partial nint Create(string? vlcDir);

    [LibraryImport(DllName, EntryPoint = "miplayer_destroy")]
    public static partial void Destroy(nint handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_string_free")]
    public static partial void StringFree(nint strPtr);

    [LibraryImport(DllName, EntryPoint = "miplayer_is_engine_ready")]
    public static partial int IsEngineReady(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_engine_version")]
    private static partial nint GetEngineVersionRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_last_error")]
    private static partial nint GetLastErrorRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_video_hwnd")]
    public static partial int SetVideoHwnd(SafeMiPlayerHandle handle, nint hwnd);

    [LibraryImport(DllName, EntryPoint = "miplayer_open_uri", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int OpenUri(SafeMiPlayerHandle handle, string uri, int addToPlaylist);

    [LibraryImport(DllName, EntryPoint = "miplayer_play")]
    public static partial int Play(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_pause")]
    public static partial int Pause(SafeMiPlayerHandle handle, int paused);

    [LibraryImport(DllName, EntryPoint = "miplayer_toggle_play_pause")]
    public static partial int TogglePlayPause(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_stop")]
    public static partial int Stop(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_seek_time_ms")]
    public static partial int SeekTimeMs(SafeMiPlayerHandle handle, long timeMs);

    [LibraryImport(DllName, EntryPoint = "miplayer_seek_position")]
    public static partial int SeekPosition(SafeMiPlayerHandle handle, float position);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_volume")]
    public static partial int SetVolume(SafeMiPlayerHandle handle, int volume);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_mute")]
    public static partial int SetMute(SafeMiPlayerHandle handle, int muted);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_rate")]
    public static partial int SetRate(SafeMiPlayerHandle handle, float rate);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_aspect_ratio", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int SetAspectRatio(SafeMiPlayerHandle handle, string? ratio);

    [LibraryImport(DllName, EntryPoint = "miplayer_load_subtitle_file", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int LoadSubtitleFile(SafeMiPlayerHandle handle, string path);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_subtitle_delay_ms")]
    public static partial int SetSubtitleDelayMs(SafeMiPlayerHandle handle, long delayMs);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_active_subtitle_text")]
    private static partial nint GetActiveSubtitleTextRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_equalizer_preset")]
    public static partial int SetEqualizerPreset(SafeMiPlayerHandle handle, int presetIndex);

    [LibraryImport(DllName, EntryPoint = "miplayer_take_snapshot", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int TakeSnapshot(SafeMiPlayerHandle handle, string outputPath);

    [LibraryImport(DllName, EntryPoint = "miplayer_tick")]
    public static partial int Tick(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_snapshot")]
    public static partial int GetSnapshot(SafeMiPlayerHandle handle, out MiPlayerSnapshot snapshot);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_add", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int PlaylistAdd(SafeMiPlayerHandle handle, string uri, string? title);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_load_m3u", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int PlaylistLoadM3u(SafeMiPlayerHandle handle, string m3uPath);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_remove")]
    public static partial int PlaylistRemove(SafeMiPlayerHandle handle, int index);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_clear")]
    public static partial int PlaylistClear(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_play_index")]
    public static partial int PlaylistPlayIndex(SafeMiPlayerHandle handle, int index);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_next")]
    public static partial int PlaylistNext(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_prev")]
    public static partial int PlaylistPrev(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_set_repeat")]
    public static partial int PlaylistSetRepeat(SafeMiPlayerHandle handle, int mode);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_set_shuffle")]
    public static partial int PlaylistSetShuffle(SafeMiPlayerHandle handle, int shuffle);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_get_json")]
    private static partial nint PlaylistGetJsonRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_recent_json")]
    private static partial nint GetRecentJsonRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_get_tracks_json")]
    private static partial nint GetTracksJsonRaw(SafeMiPlayerHandle handle);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_audio_track")]
    public static partial int SetAudioTrack(SafeMiPlayerHandle handle, int trackId);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_spu_track")]
    public static partial int SetSpuTrack(SafeMiPlayerHandle handle, int trackId);

    [LibraryImport(DllName, EntryPoint = "miplayer_set_video_adjust")]
    public static partial int SetVideoAdjust(
        SafeMiPlayerHandle handle,
        int enabled,
        float contrast,
        float brightness,
        float saturation,
        float gamma);

    [LibraryImport(DllName, EntryPoint = "miplayer_playlist_save_m3u", StringMarshalling = StringMarshalling.Utf8)]
    public static partial int PlaylistSaveM3u(SafeMiPlayerHandle handle, string outPath);

    public static string ConsumeRustString(nint ptr)
    {
        if (ptr == nint.Zero)
            return string.Empty;
        try
        {
            return Marshal.PtrToStringUTF8(ptr) ?? string.Empty;
        }
        finally
        {
            StringFree(ptr);
        }
    }

    public static string GetEngineVersion(SafeMiPlayerHandle handle) =>
        ConsumeRustString(GetEngineVersionRaw(handle));

    public static string GetLastError(SafeMiPlayerHandle handle) =>
        ConsumeRustString(GetLastErrorRaw(handle));

    public static string GetActiveSubtitleText(SafeMiPlayerHandle handle) =>
        ConsumeRustString(GetActiveSubtitleTextRaw(handle));

    public static string GetPlaylistJson(SafeMiPlayerHandle handle) =>
        ConsumeRustString(PlaylistGetJsonRaw(handle));

    public static string GetRecentJson(SafeMiPlayerHandle handle) =>
        ConsumeRustString(GetRecentJsonRaw(handle));

    public static string GetTracksJson(SafeMiPlayerHandle handle) =>
        ConsumeRustString(GetTracksJsonRaw(handle));
}
