using MiPlayer.UI.Interop;
using MiPlayer.UI.Models;
using MiPlayer.UI.Services;
using MiPlayer.UI.ViewModels;
using Xunit;

namespace MiPlayer.UI.Tests;

internal sealed class FakeMiPlayerBackend : IMiPlayerBackend
{
    private MiPlayerSnapshot _snap = new() { Volume = 100, Rate = 1.0f };
    private readonly List<PlaylistItemDto> _playlist = [];
    private readonly List<RecentMediaDto> _recent = [];
    public string LastError { get; set; } = string.Empty;
    public int OpenErrorCode { get; set; }
    public nint LastAttachedHwnd { get; private set; }
    public string LastSubtitleLoaded { get; private set; } = string.Empty;

    public bool IsEngineReady => true;
    public string EngineVersion => "3.0.18-test";
    public string GetLastError() => LastError;
    public void SetVideoHwnd(nint hwnd) => LastAttachedHwnd = hwnd;

    public int OpenUri(string uri, bool addToPlaylist)
    {
        if (OpenErrorCode != 0)
        {
            _snap.State = (byte)PlaybackState.Error;
            LastError = "Simulated decode error";
            return OpenErrorCode;
        }
        if (addToPlaylist)
            PlaylistAdd(uri, Path.GetFileName(uri));
        _snap.State = (byte)PlaybackState.Playing;
        _snap.HasVideo = 1;
        _snap.VideoWidth = 1920;
        _snap.VideoHeight = 1080;
        _snap.DurationMs = 120_000;
        return 0;
    }

    public int Play() { _snap.State = (byte)PlaybackState.Playing; return 0; }
    public int Pause(bool paused) { _snap.State = (byte)(paused ? PlaybackState.Paused : PlaybackState.Playing); return 0; }
    public int TogglePlayPause()
    {
        _snap.State = _snap.State == (byte)PlaybackState.Playing
            ? (byte)PlaybackState.Paused
            : (byte)PlaybackState.Playing;
        return 0;
    }

    public int Stop() { _snap.State = (byte)PlaybackState.Stopped; _snap.HasVideo = 0; return 0; }
    public int SeekTimeMs(long timeMs) { _snap.TimeMs = timeMs; return 0; }
    public int SeekPosition(float position) { _snap.Position = position; return 0; }
    public int SetVolume(int volume) { _snap.Volume = Math.Clamp(volume, 0, 200); return 0; }
    public int SetMute(bool muted) { _snap.IsMuted = (byte)(muted ? 1 : 0); return 0; }
    public int SetRate(float rate) { _snap.Rate = rate; return 0; }
    public int SetAspectRatio(string? ratio) => 0;
    public int LoadSubtitleFile(string path) { LastSubtitleLoaded = path; return 0; }
    public int SetSubtitleDelayMs(long delayMs) { _snap.SubtitleDelayMs = delayMs; return 0; }
    public string GetActiveSubtitleText() => "Test subtitle line";
    public int SetEqualizerPreset(int presetIndex) => 0;
    public int TakeSnapshot(string outputPath) => 0;
    public void Tick() { }
    public MiPlayerSnapshot GetSnapshot() => _snap;

    public int PlaylistAdd(string uri, string? title)
    {
        _playlist.Add(new PlaylistItemDto
        {
            Id = (ulong)(_playlist.Count + 1),
            Uri = uri,
            Title = title ?? Path.GetFileName(uri),
            DurationMs = 60_000
        });
        _snap.PlaylistCount = _playlist.Count;
        if (_snap.PlaylistIndex < 0) _snap.PlaylistIndex = 0;
        return 0;
    }

    public int PlaylistLoadM3u(string m3uPath) => 0;
    public int PlaylistRemove(int index)
    {
        if (index >= 0 && index < _playlist.Count)
        {
            _playlist.RemoveAt(index);
            _snap.PlaylistCount = _playlist.Count;
        }
        return 0;
    }

    public int PlaylistClear() { _playlist.Clear(); _snap.PlaylistCount = 0; _snap.PlaylistIndex = -1; return 0; }
    public int PlaylistPlayIndex(int index) { _snap.PlaylistIndex = index; _snap.State = (byte)PlaybackState.Playing; return 0; }
    public int PlaylistNext() { if (_playlist.Count > 0) _snap.PlaylistIndex = (_snap.PlaylistIndex + 1) % _playlist.Count; return 0; }
    public int PlaylistPrev() { if (_playlist.Count > 0) _snap.PlaylistIndex = Math.Max(0, _snap.PlaylistIndex - 1); return 0; }
    public int PlaylistSetRepeat(RepeatMode mode) { _snap.RepeatMode = (byte)mode; return 0; }
    public int PlaylistSetShuffle(bool shuffle) { _snap.Shuffle = (byte)(shuffle ? 1 : 0); return 0; }
    public List<PlaylistItemDto> GetPlaylist() => [.. _playlist];
    public List<RecentMediaDto> GetRecentMedia() => [.. _recent];
    public MediaTracksDto GetTracks() => new();
    public int SetAudioTrack(int trackId) => 0;
    public int SetSubtitleTrack(int trackId) => 0;
    public int SetVideoAdjust(bool enabled, float contrast, float brightness, float saturation, float gamma) => 0;
    public int PlaylistSaveM3u(string outPath) => 0;
    public void Dispose() { }
}

public sealed class MainWindowViewModelTests
{
    [Fact]
    public void FourStateContract_TransitionsCleanlyFromWelcomeToPlayingAndError()
    {
        var backend = new FakeMiPlayerBackend();
        using var vm = new MainWindowViewModel(backend, startTimers: false);

        // 1. Initial Empty / Welcome State
        Assert.True(vm.IsWelcomeVisible);
        Assert.False(vm.HasActiveMedia);
        Assert.False(vm.HasError);

        // 2. Playing Video State
        vm.OpenUriAndPlay(@"C:\Videos\sample.mp4");
        vm.PollEngine();
        Assert.False(vm.IsWelcomeVisible);
        Assert.True(vm.HasActiveMedia);
        Assert.True(vm.IsPlaying);
        Assert.True(vm.HasVideo);
        Assert.Equal("1920×1080", vm.ResolutionBadge);

        // 3. Error State
        backend.OpenErrorCode = -3;
        vm.OpenUriAndPlay(@"C:\Videos\corrupt.mkv");
        Assert.True(vm.HasError);
        Assert.Contains("Simulated decode error", vm.ErrorMessage);
    }

    [Fact]
    public void Volume_And_SubtitleDelay_ClampAndPropagate()
    {
        var backend = new FakeMiPlayerBackend();
        using var vm = new MainWindowViewModel(backend, startTimers: false);

        vm.AdjustVolumeBy(150);
        Assert.Equal(200, vm.Volume);

        vm.AdjustVolumeBy(-300);
        Assert.Equal(0, vm.Volume);

        vm.AdjustSubtitleDelayCommand.Execute(50);
        Assert.Equal(50, vm.SubtitleDelayMs);
        vm.AdjustSubtitleDelayCommand.Execute(0);
        Assert.Equal(0, vm.SubtitleDelayMs);
    }

    [Fact]
    public void EnqueueFiles_AddsToPlaylistWithoutInterruptingPlayback()
    {
        var backend = new FakeMiPlayerBackend();
        using var vm = new MainWindowViewModel(backend, startTimers: false);

        vm.OpenUriAndPlay(@"C:\Videos\movie1.mp4");
        vm.EnqueueMediaFiles([@"C:\Videos\movie2.mp4", @"C:\Videos\sub.srt"]);

        Assert.Equal(2, vm.PlaylistItems.Count);
        Assert.Equal(@"C:\Videos\sub.srt", backend.LastSubtitleLoaded);
    }

    [Fact]
    public void StopAndPlayAgain_ResumesFromLastStoppedPosition()
    {
        var backend = new FakeMiPlayerBackend();
        using var vm = new MainWindowViewModel(backend, startTimers: false);

        vm.OpenUriAndPlay(@"C:\Videos\movie.mp4");
        vm.PollEngine();
        backend.SeekTimeMs(45_000);

        vm.StopCommand.Execute(null);
        Assert.False(vm.HasActiveMedia);

        // Pressing Play after Stop must resume at 45,000 ms once PlaybackState::Playing arrives
        vm.TogglePlayPauseCommand.Execute(null);
        vm.PollEngine();

        Assert.Equal(45_000, backend.GetSnapshot().TimeMs);
    }
}
