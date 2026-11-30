using System.Text.Json;
using MiPlayer.UI.Interop;
using MiPlayer.UI.Models;

namespace MiPlayer.UI.Services;

/// <summary>
/// Production backend delegating all state, parsing, caching, and LibVLC coordination
/// to the Rust Control Plane (miplayer_core.dll).
/// </summary>
public sealed class RustMiPlayerBackend : IMiPlayerBackend
{
    private readonly SafeMiPlayerHandle _handle;
    private bool _disposed;

    public RustMiPlayerBackend(string? preferredVlcDir = null)
    {
        nint raw = MiPlayerNative.Create(preferredVlcDir);
        if (raw == nint.Zero)
        {
            throw new InvalidOperationException("Failed to allocate Rust MiPlayerController.");
        }
        _handle = new SafeMiPlayerHandle(raw);
    }

    public bool IsEngineReady => !_disposed && MiPlayerNative.IsEngineReady(_handle) != 0;

    public string EngineVersion => _disposed ? "disposed" : MiPlayerNative.GetEngineVersion(_handle);

    public string GetLastError() => _disposed ? string.Empty : MiPlayerNative.GetLastError(_handle);

    public void SetVideoHwnd(nint hwnd)
    {
        if (!_disposed)
            MiPlayerNative.SetVideoHwnd(_handle, hwnd);
    }

    public int OpenUri(string uri, bool addToPlaylist) =>
        _disposed ? -1 : MiPlayerNative.OpenUri(_handle, uri, addToPlaylist ? 1 : 0);

    public int Play() => _disposed ? -1 : MiPlayerNative.Play(_handle);

    public int Pause(bool paused) => _disposed ? -1 : MiPlayerNative.Pause(_handle, paused ? 1 : 0);

    public int TogglePlayPause() => _disposed ? -1 : MiPlayerNative.TogglePlayPause(_handle);

    public int Stop() => _disposed ? -1 : MiPlayerNative.Stop(_handle);

    public int SeekTimeMs(long timeMs) => _disposed ? -1 : MiPlayerNative.SeekTimeMs(_handle, timeMs);

    public int SeekPosition(float position) => _disposed ? -1 : MiPlayerNative.SeekPosition(_handle, position);

    public int SetVolume(int volume) => _disposed ? -1 : MiPlayerNative.SetVolume(_handle, volume);

    public int SetMute(bool muted) => _disposed ? -1 : MiPlayerNative.SetMute(_handle, muted ? 1 : 0);

    public int SetRate(float rate) => _disposed ? -1 : MiPlayerNative.SetRate(_handle, rate);

    public int SetAspectRatio(string? ratio) => _disposed ? -1 : MiPlayerNative.SetAspectRatio(_handle, ratio);

    public int LoadSubtitleFile(string path) => _disposed ? -1 : MiPlayerNative.LoadSubtitleFile(_handle, path);

    public int SetSubtitleDelayMs(long delayMs) => _disposed ? -1 : MiPlayerNative.SetSubtitleDelayMs(_handle, delayMs);

    public string GetActiveSubtitleText() =>
        _disposed ? string.Empty : MiPlayerNative.GetActiveSubtitleText(_handle);

    public int SetEqualizerPreset(int presetIndex) =>
        _disposed ? -1 : MiPlayerNative.SetEqualizerPreset(_handle, presetIndex);

    public int TakeSnapshot(string outputPath) =>
        _disposed ? -1 : MiPlayerNative.TakeSnapshot(_handle, outputPath);

    public void Tick()
    {
        if (!_disposed)
            MiPlayerNative.Tick(_handle);
    }

    public MiPlayerSnapshot GetSnapshot()
    {
        if (_disposed)
            return default;
        MiPlayerNative.GetSnapshot(_handle, out var snap);
        return snap;
    }

    public int PlaylistAdd(string uri, string? title) =>
        _disposed ? -1 : MiPlayerNative.PlaylistAdd(_handle, uri, title);

    public int PlaylistLoadM3u(string m3uPath) =>
        _disposed ? -1 : MiPlayerNative.PlaylistLoadM3u(_handle, m3uPath);

    public int PlaylistRemove(int index) =>
        _disposed ? -1 : MiPlayerNative.PlaylistRemove(_handle, index);

    public int PlaylistClear() =>
        _disposed ? -1 : MiPlayerNative.PlaylistClear(_handle);

    public int PlaylistPlayIndex(int index) =>
        _disposed ? -1 : MiPlayerNative.PlaylistPlayIndex(_handle, index);

    public int PlaylistNext() => _disposed ? -1 : MiPlayerNative.PlaylistNext(_handle);

    public int PlaylistPrev() => _disposed ? -1 : MiPlayerNative.PlaylistPrev(_handle);

    public int PlaylistSetRepeat(RepeatMode mode) =>
        _disposed ? -1 : MiPlayerNative.PlaylistSetRepeat(_handle, (int)mode);

    public int PlaylistSetShuffle(bool shuffle) =>
        _disposed ? -1 : MiPlayerNative.PlaylistSetShuffle(_handle, shuffle ? 1 : 0);

    public List<PlaylistItemDto> GetPlaylist()
    {
        if (_disposed)
            return [];
        string json = MiPlayerNative.GetPlaylistJson(_handle);
        if (string.IsNullOrWhiteSpace(json))
            return [];
        try
        {
            return JsonSerializer.Deserialize(json, MiPlayerJsonContext.Default.ListPlaylistItemDto) ?? [];
        }
        catch (JsonException)
        {
            return [];
        }
    }

    public List<RecentMediaDto> GetRecentMedia()
    {
        if (_disposed)
            return [];
        string json = MiPlayerNative.GetRecentJson(_handle);
        if (string.IsNullOrWhiteSpace(json))
            return [];
        try
        {
            return JsonSerializer.Deserialize(json, MiPlayerJsonContext.Default.ListRecentMediaDto) ?? [];
        }
        catch (JsonException)
        {
            return [];
        }
    }

    public MediaTracksDto GetTracks()
    {
        if (_disposed)
            return new MediaTracksDto();
        string json = MiPlayerNative.GetTracksJson(_handle);
        if (string.IsNullOrWhiteSpace(json))
            return new MediaTracksDto();
        try
        {
            return JsonSerializer.Deserialize(json, MiPlayerJsonContext.Default.MediaTracksDto) ?? new MediaTracksDto();
        }
        catch (JsonException)
        {
            return new MediaTracksDto();
        }
    }

    public int SetAudioTrack(int trackId) =>
        _disposed ? -1 : MiPlayerNative.SetAudioTrack(_handle, trackId);

    public int SetSubtitleTrack(int trackId) =>
        _disposed ? -1 : MiPlayerNative.SetSpuTrack(_handle, trackId);

    public int SetVideoAdjust(bool enabled, float contrast, float brightness, float saturation, float gamma) =>
        _disposed ? -1 : MiPlayerNative.SetVideoAdjust(_handle, enabled ? 1 : 0, contrast, brightness, saturation, gamma);

    public int PlaylistSaveM3u(string outPath) =>
        _disposed ? -1 : MiPlayerNative.PlaylistSaveM3u(_handle, outPath);

    public void Dispose()
    {
        if (_disposed)
            return;
        _disposed = true;
        _handle.Dispose();
    }
}
