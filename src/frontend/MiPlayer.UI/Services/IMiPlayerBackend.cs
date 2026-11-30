using MiPlayer.UI.Interop;
using MiPlayer.UI.Models;

namespace MiPlayer.UI.Services;

/// <summary>
/// Contract isolating UI ViewModel from the Rust Control Plane FFI boundary.
/// Enables deterministic unit testing alongside native execution.
/// </summary>
public interface IMiPlayerBackend : IDisposable
{
    bool IsEngineReady { get; }
    string EngineVersion { get; }
    string GetLastError();
    void SetVideoHwnd(nint hwnd);
    int OpenUri(string uri, bool addToPlaylist);
    int Play();
    int Pause(bool paused);
    int TogglePlayPause();
    int Stop();
    int SeekTimeMs(long timeMs);
    int SeekPosition(float position);
    int SetVolume(int volume);
    int SetMute(bool muted);
    int SetRate(float rate);
    int SetAspectRatio(string? ratio);
    int LoadSubtitleFile(string path);
    int SetSubtitleDelayMs(long delayMs);
    string GetActiveSubtitleText();
    int SetEqualizerPreset(int presetIndex);
    int TakeSnapshot(string outputPath);
    void Tick();
    MiPlayerSnapshot GetSnapshot();
    int PlaylistAdd(string uri, string? title);
    int PlaylistLoadM3u(string m3uPath);
    int PlaylistRemove(int index);
    int PlaylistClear();
    int PlaylistPlayIndex(int index);
    int PlaylistNext();
    int PlaylistPrev();
    int PlaylistSetRepeat(RepeatMode mode);
    int PlaylistSetShuffle(bool shuffle);
    List<PlaylistItemDto> GetPlaylist();
    List<RecentMediaDto> GetRecentMedia();
    MediaTracksDto GetTracks();
    int SetAudioTrack(int trackId);
    int SetSubtitleTrack(int trackId);
    int SetVideoAdjust(bool enabled, float contrast, float brightness, float saturation, float gamma);
    int PlaylistSaveM3u(string outPath);
}
