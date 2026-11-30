using System.Collections.ObjectModel;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using MiPlayer.UI.Interop;
using MiPlayer.UI.Models;
using MiPlayer.UI.Services;

namespace MiPlayer.UI.ViewModels;

/// <summary>
/// Central MVVM ViewModel implementing the 4-State UI Contract (Loading, Empty, Success, Error),
/// playlist orchestration, subtitle sync, audio/video controls, and thread-safe UI polling.
/// </summary>
public sealed partial class MainWindowViewModel : ObservableObject, IDisposable
{
    private readonly IMiPlayerBackend _backend;
    private readonly DispatcherTimer? _pollTimer;
    private readonly DispatcherTimer? _osdTimer;
    private bool _isUpdatingFromEngine;
    private int _lastPlaylistCount = -1;
    private int _lastPlaylistIndex = -2;
    private long _lastTracksProbeMs = -5000;
    private float _appliedSpeed = 1.0f;
    private string _appliedAspectRatio = "default";
    private int _appliedEqualizer = -1;
    private bool _disposed;

    public MainWindowViewModel() : this(new RustMiPlayerBackend(), startTimers: true)
    {
    }

    public MainWindowViewModel(IMiPlayerBackend backend, bool startTimers = true)
    {
        _backend = backend ?? throw new ArgumentNullException(nameof(backend));

        SpeedOptions =
        [
            new OptionItem<float>("0.5x", 0.5f),
            new OptionItem<float>("0.75x", 0.75f),
            new OptionItem<float>("1.0x", 1.0f),
            new OptionItem<float>("1.25x", 1.25f),
            new OptionItem<float>("1.5x", 1.5f),
            new OptionItem<float>("2.0x", 2.0f)
        ];

        AspectRatioOptions =
        [
            new OptionItem<string>("Mặc định", "default"),
            new OptionItem<string>("16:9", "16:9"),
            new OptionItem<string>("4:3", "4:3"),
            new OptionItem<string>("21:9", "21:9"),
            new OptionItem<string>("1:1", "1:1")
        ];

        EqualizerOptions =
        [
            new OptionItem<int>("Tắt Equalizer", -1),
            new OptionItem<int>("Flat", 0),
            new OptionItem<int>("Classical", 1),
            new OptionItem<int>("Club", 2),
            new OptionItem<int>("Dance", 3),
            new OptionItem<int>("Full Bass", 4),
            new OptionItem<int>("Headphones", 7),
            new OptionItem<int>("Pop", 11),
            new OptionItem<int>("Rock", 13),
            new OptionItem<int>("Techno", 17)
        ];

        _isUpdatingFromEngine = true;
        try
        {
            SelectedSpeed = SpeedOptions[2];
            SelectedAspectRatio = AspectRatioOptions[0];
            SelectedEqualizer = EqualizerOptions[0];

            EngineReady = _backend.IsEngineReady;
            EngineBadge = EngineReady
                ? $"Rust Core + LibVLC {_backend.EngineVersion}"
                : "Rust Core (Chưa thấy LibVLC DLL)";

            if (!EngineReady)
            {
                string err = _backend.GetLastError();
                if (!string.IsNullOrWhiteSpace(err))
                {
                    HasError = true;
                    ErrorMessage = $"Không tìm thấy thư viện LibVLC Data Plane. {err}";
                }
            }

            var initialSnap = _backend.GetSnapshot();
            Volume = initialSnap.Volume > 0 ? initialSnap.Volume : 100;
            IsOsdVisible = false;
        }
        finally
        {
            _isUpdatingFromEngine = false;
        }

        RefreshRecentMedia();

        if (startTimers)
        {
            _pollTimer = new DispatcherTimer(TimeSpan.FromMilliseconds(50), DispatcherPriority.Normal, (_, _) => PollEngine());
            _pollTimer.Start();

            _osdTimer = new DispatcherTimer(TimeSpan.FromSeconds(2.2), DispatcherPriority.Background, (_, _) =>
            {
                IsOsdVisible = false;
                _osdTimer?.Stop();
            });
        }
    }

    public ObservableCollection<PlaylistItemDto> PlaylistItems { get; } = [];
    public ObservableCollection<RecentMediaDto> RecentItems { get; } = [];
    public ObservableCollection<TrackInfoDto> AudioTracks { get; } = [];
    public ObservableCollection<TrackInfoDto> SubtitleTracks { get; } = [];

    public List<OptionItem<float>> SpeedOptions { get; }
    public List<OptionItem<string>> AspectRatioOptions { get; }
    public List<OptionItem<int>> EqualizerOptions { get; }

    [ObservableProperty]
    private bool _engineReady;

    [ObservableProperty]
    private string _engineBadge = "MiPlayer Engine";

    [ObservableProperty]
    private string _currentTitle = "MiPlayer";

    [ObservableProperty]
    private string _currentUri = string.Empty;

    [ObservableProperty]
    private PlaybackState _playerState = PlaybackState.Idle;

    [ObservableProperty]
    private string _statusLabel = "Sẵn sàng";

    [ObservableProperty]
    private bool _isPlaying;

    [ObservableProperty]
    private bool _isLoading;

    [ObservableProperty]
    private bool _hasError;

    [ObservableProperty]
    private string _errorMessage = string.Empty;

    [ObservableProperty]
    private bool _hasActiveMedia;

    [ObservableProperty]
    private bool _hasVideo;

    [ObservableProperty]
    private bool _isVideoHostActive;

    [ObservableProperty]
    private double _seekPosition;

    [ObservableProperty]
    private bool _isUserSeeking;

    [ObservableProperty]
    private string _elapsedText = "00:00";

    [ObservableProperty]
    private string _durationText = "00:00";

    [ObservableProperty]
    private double _bufferingProgress;

    [ObservableProperty]
    private int _volume = 100;

    [ObservableProperty]
    private bool _isMuted;

    [ObservableProperty]
    private string _resolutionBadge = "Sẵn sàng";

    [ObservableProperty]
    private bool _isSidebarOpen = true;

    [ObservableProperty]
    private bool _isFullscreen;

    [ObservableProperty]
    private bool _isAlwaysOnTop;

    [ObservableProperty]
    private RepeatMode _repeatMode = RepeatMode.None;

    [ObservableProperty]
    private bool _isShuffle;

    [ObservableProperty]
    private long _subtitleDelayMs;

    [ObservableProperty]
    private string _activeSubtitlePreview = string.Empty;

    [ObservableProperty]
    private string _osdMessage = string.Empty;

    [ObservableProperty]
    private bool _isOsdVisible;

    [ObservableProperty]
    private OptionItem<float>? _selectedSpeed;

    [ObservableProperty]
    private OptionItem<string>? _selectedAspectRatio;

    [ObservableProperty]
    private OptionItem<int>? _selectedEqualizer;

    [ObservableProperty]
    private TrackInfoDto? _selectedAudioTrack;

    [ObservableProperty]
    private TrackInfoDto? _selectedSubtitleTrack;

    // Derived 4-State UI Visibility helpers
    public bool IsWelcomeVisible => !HasActiveMedia && !IsLoading;
    public bool IsAudioOnlyVisible => HasActiveMedia && !HasVideo && !IsLoading;
    public bool IsPlaylistEmpty => PlaylistItems.Count == 0;
    public bool IsRecentEmpty => RecentItems.Count == 0;
    public string WindowTitle => HasActiveMedia && !string.IsNullOrWhiteSpace(CurrentTitle) && CurrentTitle != "MiPlayer"
        ? $"{CurrentTitle} — MiPlayer"
        : "MiPlayer";
    public string PlayPauseIcon => IsPlaying ? "⏸" : "▶";
    public string MuteIcon => (IsMuted || Volume == 0) ? "🔇" : Volume < 50 ? "🔉" : "🔊";
    public string RepeatLabel => RepeatMode switch
    {
        RepeatMode.One => "Lặp 1",
        RepeatMode.All => "Lặp tất",
        _ => "Không lặp"
    };
    public string ShuffleLabel => IsShuffle ? "🔀 Đang xáo" : "🔀 Tuần tự";

    partial void OnCurrentTitleChanged(string value) => OnPropertyChanged(nameof(WindowTitle));

    partial void OnHasActiveMediaChanged(bool value)
    {
        OnPropertyChanged(nameof(IsWelcomeVisible));
        OnPropertyChanged(nameof(IsAudioOnlyVisible));
        OnPropertyChanged(nameof(WindowTitle));
    }

    partial void OnHasVideoChanged(bool value)
    {
        OnPropertyChanged(nameof(IsAudioOnlyVisible));
    }

    partial void OnIsLoadingChanged(bool value)
    {
        OnPropertyChanged(nameof(IsWelcomeVisible));
        OnPropertyChanged(nameof(IsAudioOnlyVisible));
    }

    partial void OnIsPlayingChanged(bool value) => OnPropertyChanged(nameof(PlayPauseIcon));

    partial void OnIsMutedChanged(bool value) => OnPropertyChanged(nameof(MuteIcon));

    partial void OnVolumeChanged(int value)
    {
        OnPropertyChanged(nameof(MuteIcon));
        if (!_isUpdatingFromEngine)
        {
            _backend.SetVolume(value);
            ShowOsd($"Âm lượng: {value}%");
        }
    }

    partial void OnRepeatModeChanged(RepeatMode value) => OnPropertyChanged(nameof(RepeatLabel));

    partial void OnIsShuffleChanged(bool value) => OnPropertyChanged(nameof(ShuffleLabel));

    partial void OnSelectedSpeedChanged(OptionItem<float>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && Math.Abs(value.Value - _appliedSpeed) > 0.001f)
        {
            _appliedSpeed = value.Value;
            _backend.SetRate(value.Value);
            ShowOsd($"Tốc độ: {value.Label}");
        }
    }

    partial void OnSelectedAspectRatioChanged(OptionItem<string>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && value.Value != _appliedAspectRatio)
        {
            _appliedAspectRatio = value.Value;
            _backend.SetAspectRatio(value.Value);
            ShowOsd($"Tỷ lệ khung hình: {value.Label}");
        }
    }

    partial void OnSelectedEqualizerChanged(OptionItem<int>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && value.Value != _appliedEqualizer)
        {
            _appliedEqualizer = value.Value;
            _backend.SetEqualizerPreset(value.Value);
            ShowOsd($"Equalizer: {value.Label}");
        }
    }

    partial void OnSelectedAudioTrackChanged(TrackInfoDto? value)
    {
        if (value is not null && !_isUpdatingFromEngine)
        {
            _backend.SetAudioTrack(value.Id);
        }
    }

    partial void OnSelectedSubtitleTrackChanged(TrackInfoDto? value)
    {
        if (value is not null && !_isUpdatingFromEngine)
        {
            _backend.SetSubtitleTrack(value.Id);
        }
    }

    public void AttachVideoHwnd(nint hwnd)
    {
        _backend.SetVideoHwnd(hwnd);
    }

    public void ShowOsd(string message)
    {
        OsdMessage = message;
        IsOsdVisible = true;
        _osdTimer?.Stop();
        _osdTimer?.Start();
    }

    public void EnqueueMediaFiles(IEnumerable<string> paths)
    {
        foreach (string path in paths.Where(p => !string.IsNullOrWhiteSpace(p)))
        {
            string ext = Path.GetExtension(path).ToLowerInvariant();
            if (ext is ".m3u" or ".m3u8")
            {
                int rc = _backend.PlaylistLoadM3u(path);
                if (rc != 0)
                {
                    HasError = true;
                    ErrorMessage = _backend.GetLastError();
                }
            }
            else if (ext is ".srt" or ".vtt" or ".ass" or ".ssa")
            {
                LoadSubtitleFromPath(path);
            }
            else
            {
                _backend.PlaylistAdd(path, null);
            }
        }
        RefreshPlaylistFromRust();
        ShowOsd($"Danh sách phát: {PlaylistItems.Count} mục");
    }

    public void OpenMediaFiles(IEnumerable<string> paths)
    {
        var fileList = paths.Where(p => !string.IsNullOrWhiteSpace(p)).ToList();
        if (fileList.Count == 0)
            return;

        HasError = false;
        ErrorMessage = string.Empty;

        string? firstMediaToPlay = null;
        foreach (string path in fileList)
        {
            string ext = Path.GetExtension(path).ToLowerInvariant();
            if (ext is ".m3u" or ".m3u8")
            {
                int rc = _backend.PlaylistLoadM3u(path);
                if (rc != 0)
                {
                    HasError = true;
                    ErrorMessage = _backend.GetLastError();
                }
            }
            else if (ext is ".srt" or ".vtt" or ".ass" or ".ssa")
            {
                LoadSubtitleFromPath(path);
            }
            else
            {
                if (firstMediaToPlay is null)
                {
                    firstMediaToPlay = path;
                }
                else
                {
                    _backend.PlaylistAdd(path, null);
                }
            }
        }

        if (firstMediaToPlay is not null)
        {
            OpenUriAndPlay(firstMediaToPlay, addToPlaylist: true);
        }
        else
        {
            RefreshPlaylistFromRust();
            if (PlaylistItems.Count > 0 && !HasActiveMedia)
            {
                PlayPlaylistIndex(0);
            }
        }
    }

    public void OpenUriAndPlay(string uri, bool addToPlaylist = true)
    {
        if (string.IsNullOrWhiteSpace(uri))
            return;

        HasError = false;
        ErrorMessage = string.Empty;
        CurrentUri = uri;
        CurrentTitle = Path.GetFileName(uri);
        if (string.IsNullOrWhiteSpace(CurrentTitle))
            CurrentTitle = uri;

        IsLoading = true;
        HasActiveMedia = true;
        IsVideoHostActive = true;
        StatusLabel = "Đang mở...";

        int rc = _backend.OpenUri(uri, addToPlaylist);
        if (rc != 0)
        {
            IsLoading = false;
            HasError = true;
            ErrorMessage = _backend.GetLastError();
            StatusLabel = "Lỗi phát";
        }
        else
        {
            ShowOsd($"Đang mở: {CurrentTitle}");
        }

        RefreshPlaylistFromRust();
        RefreshRecentMedia();
    }

    public void LoadSubtitleFromPath(string path)
    {
        if (string.IsNullOrWhiteSpace(path))
            return;
        int rc = _backend.LoadSubtitleFile(path);
        if (rc != 0)
        {
            HasError = true;
            ErrorMessage = _backend.GetLastError();
        }
        else
        {
            ShowOsd($"Đã nạp phụ đề: {Path.GetFileName(path)}");
            ProbeTracks();
        }
    }

    public void CommitUserSeek(double normalizedPos)
    {
        float clamped = (float)Math.Clamp(normalizedPos, 0.0, 1.0);
        _backend.SeekPosition(clamped);
        IsUserSeeking = false;
    }

    public void AdjustSeekBySeconds(int deltaSeconds)
    {
        if (!HasActiveMedia)
            return;
        var snap = _backend.GetSnapshot();
        long targetMs = Math.Clamp(snap.TimeMs + deltaSeconds * 1000L, 0, Math.Max(snap.DurationMs, snap.TimeMs + deltaSeconds * 1000L));
        _backend.SeekTimeMs(targetMs);
        ShowOsd(deltaSeconds >= 0 ? $"Tua tới +{deltaSeconds}s" : $"Tua lùi {deltaSeconds}s");
    }

    public void AdjustVolumeBy(int delta)
    {
        Volume = Math.Clamp(Volume + delta, 0, 200);
    }

    public void RefreshPlaylistFromRust()
    {
        var items = _backend.GetPlaylist();
        var snap = _backend.GetSnapshot();

        PlaylistItems.Clear();
        for (int i = 0; i < items.Count; i++)
        {
            items[i].IsCurrent = i == snap.PlaylistIndex;
            PlaylistItems.Add(items[i]);
        }

        _lastPlaylistCount = items.Count;
        _lastPlaylistIndex = snap.PlaylistIndex;
        OnPropertyChanged(nameof(IsPlaylistEmpty));
    }

    public void RefreshRecentMedia()
    {
        var recents = _backend.GetRecentMedia();
        RecentItems.Clear();
        foreach (var item in recents)
        {
            RecentItems.Add(item);
        }
        OnPropertyChanged(nameof(IsRecentEmpty));
    }

    public void PollEngine()
    {
        if (_disposed)
            return;

        _backend.Tick();
        var snap = _backend.GetSnapshot();

        _isUpdatingFromEngine = true;
        try
        {
            var state = (PlaybackState)snap.State;
            PlayerState = state;
            IsPlaying = state == PlaybackState.Playing;
            IsLoading = state is PlaybackState.Opening or PlaybackState.Buffering;
            BufferingProgress = snap.BufferingPct;

            HasActiveMedia = state is PlaybackState.Opening or PlaybackState.Buffering or PlaybackState.Playing or PlaybackState.Paused;
            HasVideo = snap.HasVideo != 0;
            IsVideoHostActive = HasActiveMedia;

            StatusLabel = state switch
            {
                PlaybackState.Idle => "Sẵn sàng",
                PlaybackState.Opening => "Đang mở luồng...",
                PlaybackState.Buffering => $"Đang đệm {snap.BufferingPct:0}%",
                PlaybackState.Playing => "Đang phát",
                PlaybackState.Paused => "Tạm dừng",
                PlaybackState.Stopped => "Đã dừng",
                PlaybackState.Ended => "Đã phát xong",
                PlaybackState.Error => "Gặp sự cố phát",
                _ => "Sẵn sàng"
            };

            if (state == PlaybackState.Error && !HasError)
            {
                HasError = true;
                string err = _backend.GetLastError();
                ErrorMessage = string.IsNullOrWhiteSpace(err) ? "Không thể giải mã hoặc kết nối tới nguồn media." : err;
            }

            if (!IsUserSeeking && snap.DurationMs > 0)
            {
                SeekPosition = Math.Clamp(snap.Position, 0f, 1f);
            }

            ElapsedText = FormatDuration(snap.TimeMs);
            DurationText = FormatDuration(snap.DurationMs);
            IsMuted = snap.IsMuted != 0;
            SubtitleDelayMs = snap.SubtitleDelayMs;
            RepeatMode = (RepeatMode)snap.RepeatMode;
            IsShuffle = snap.Shuffle != 0;

            if (snap.VideoWidth > 0 && snap.VideoHeight > 0)
            {
                ResolutionBadge = $"{snap.VideoWidth}×{snap.VideoHeight}";
            }
            else if (HasActiveMedia)
            {
                ResolutionBadge = "Audio Mode";
            }
            else
            {
                ResolutionBadge = "Sẵn sàng";
            }

            if (snap.PlaylistCount != _lastPlaylistCount || snap.PlaylistIndex != _lastPlaylistIndex)
            {
                RefreshPlaylistFromRust();
                if (snap.PlaylistIndex >= 0 && snap.PlaylistIndex < PlaylistItems.Count)
                {
                    CurrentTitle = PlaylistItems[snap.PlaylistIndex].Title;
                    CurrentUri = PlaylistItems[snap.PlaylistIndex].Uri;
                }
            }
            else if (snap.DurationMs > 0
                     && snap.PlaylistIndex >= 0
                     && snap.PlaylistIndex < PlaylistItems.Count
                     && PlaylistItems[snap.PlaylistIndex].DurationMs <= 0)
            {
                RefreshPlaylistFromRust();
            }

            if (HasActiveMedia && snap.TimeMs - _lastTracksProbeMs > 2500)
            {
                _lastTracksProbeMs = snap.TimeMs;
                ProbeTracks();
            }

            if (HasActiveMedia)
            {
                ActiveSubtitlePreview = _backend.GetActiveSubtitleText();
            }
            else
            {
                ActiveSubtitlePreview = string.Empty;
            }
        }
        finally
        {
            _isUpdatingFromEngine = false;
        }
    }

    private void ProbeTracks()
    {
        var tracks = _backend.GetTracks();
        bool prev = _isUpdatingFromEngine;
        _isUpdatingFromEngine = true;
        try
        {
            if (AudioTracks.Count != tracks.AudioTracks.Count)
            {
                AudioTracks.Clear();
                foreach (var t in tracks.AudioTracks) AudioTracks.Add(t);
                SelectedAudioTrack = AudioTracks.FirstOrDefault(t => t.Id == tracks.CurrentAudioId);
            }
            if (SubtitleTracks.Count != tracks.SubtitleTracks.Count)
            {
                SubtitleTracks.Clear();
                foreach (var s in tracks.SubtitleTracks) SubtitleTracks.Add(s);
                SelectedSubtitleTrack = SubtitleTracks.FirstOrDefault(s => s.Id == tracks.CurrentSpuId);
            }
        }
        finally
        {
            _isUpdatingFromEngine = prev;
        }
    }

    public static string FormatDuration(long ms)
    {
        if (ms <= 0)
            return "00:00";
        var ts = TimeSpan.FromMilliseconds(ms);
        return ts.TotalHours >= 1 ? ts.ToString(@"hh\:mm\:ss") : ts.ToString(@"mm\:ss");
    }

    [RelayCommand]
    private void TogglePlayPause()
    {
        if (!HasActiveMedia && PlaylistItems.Count > 0)
        {
            PlayPlaylistIndex(0);
            return;
        }
        _backend.TogglePlayPause();
    }

    [RelayCommand]
    private void Stop()
    {
        _backend.Stop();
        HasActiveMedia = false;
        HasVideo = false;
        IsVideoHostActive = false;
        SeekPosition = 0;
        ElapsedText = "00:00";
        DurationText = "00:00";
        ActiveSubtitlePreview = string.Empty;
        StatusLabel = "Đã dừng";
    }

    [RelayCommand]
    private void NextTrack()
    {
        _backend.PlaylistNext();
        RefreshPlaylistFromRust();
    }

    [RelayCommand]
    private void PreviousTrack()
    {
        _backend.PlaylistPrev();
        RefreshPlaylistFromRust();
    }

    [RelayCommand]
    private void SeekBackward() => AdjustSeekBySeconds(-10);

    [RelayCommand]
    private void SeekForward() => AdjustSeekBySeconds(10);

    [RelayCommand]
    private void ToggleMute()
    {
        bool next = !IsMuted;
        IsMuted = next;
        _backend.SetMute(next);
        ShowOsd(next ? "Đã tắt tiếng" : $"Âm lượng: {Volume}%");
    }

    [RelayCommand]
    private void ToggleSidebar() => IsSidebarOpen = !IsSidebarOpen;

    [RelayCommand]
    private void ToggleAlwaysOnTop()
    {
        IsAlwaysOnTop = !IsAlwaysOnTop;
        ShowOsd(IsAlwaysOnTop ? "Đã ghim cửa sổ trên cùng" : "Đã bỏ ghim cửa sổ");
    }

    [RelayCommand]
    private void ToggleFullscreen() => IsFullscreen = !IsFullscreen;

    [RelayCommand]
    private void CycleRepeatMode()
    {
        var next = RepeatMode switch
        {
            RepeatMode.None => RepeatMode.All,
            RepeatMode.All => RepeatMode.One,
            _ => RepeatMode.None
        };
        RepeatMode = next;
        _backend.PlaylistSetRepeat(next);
        ShowOsd($"Chế độ lặp: {RepeatLabel}");
    }

    [RelayCommand]
    private void ToggleShuffle()
    {
        bool next = !IsShuffle;
        IsShuffle = next;
        _backend.PlaylistSetShuffle(next);
        ShowOsd(next ? "Bật phát ngẫu nhiên" : "Tắt phát ngẫu nhiên");
    }

    [RelayCommand]
    private void PlayPlaylistIndex(int index)
    {
        HasError = false;
        int rc = _backend.PlaylistPlayIndex(index);
        if (rc != 0)
        {
            HasError = true;
            ErrorMessage = _backend.GetLastError();
        }
        RefreshPlaylistFromRust();
    }

    [RelayCommand]
    private void RemovePlaylistIndex(int index)
    {
        _backend.PlaylistRemove(index);
        RefreshPlaylistFromRust();
    }

    [RelayCommand]
    private void RemovePlaylistItem(PlaylistItemDto? item)
    {
        if (item is null)
            return;
        int idx = PlaylistItems.IndexOf(item);
        if (idx >= 0)
        {
            _backend.PlaylistRemove(idx);
            RefreshPlaylistFromRust();
        }
    }

    [RelayCommand]
    private void ClearPlaylist()
    {
        _backend.PlaylistClear();
        RefreshPlaylistFromRust();
    }

    [RelayCommand]
    private void OpenRecentItem(RecentMediaDto? item)
    {
        if (item is not null && !string.IsNullOrWhiteSpace(item.Uri))
        {
            OpenUriAndPlay(item.Uri, addToPlaylist: true);
        }
    }

    [RelayCommand]
    private void AdjustSubtitleDelay(int deltaMs)
    {
        long next = deltaMs == 0 ? 0 : SubtitleDelayMs + deltaMs;
        SubtitleDelayMs = next;
        _backend.SetSubtitleDelayMs(next);
        ShowOsd($"Độ trễ phụ đề: {next:+#;-#;0} ms");
    }

    [RelayCommand]
    private void TakeSnapshot()
    {
        if (!HasActiveMedia)
            return;
        string picturesDir = Environment.GetFolderPath(Environment.SpecialFolder.MyPictures);
        string dir = Path.Combine(string.IsNullOrWhiteSpace(picturesDir) ? Path.GetTempPath() : picturesDir, "MiPlayer");
        Directory.CreateDirectory(dir);
        string outPath = Path.Combine(dir, $"MiPlayer_{DateTime.Now:yyyyMMdd_HHmmss}.png");
        int rc = _backend.TakeSnapshot(outPath);
        if (rc == 0)
        {
            ShowOsd($"Đã chụp màn hình: {Path.GetFileName(outPath)}");
        }
        else
        {
            ShowOsd("Không thể chụp ảnh màn hình");
        }
    }

    [RelayCommand]
    private void RetryLastMedia()
    {
        if (!string.IsNullOrWhiteSpace(CurrentUri))
        {
            OpenUriAndPlay(CurrentUri, addToPlaylist: false);
        }
        else
        {
            DismissError();
        }
    }

    [RelayCommand]
    private void DismissError()
    {
        HasError = false;
        ErrorMessage = string.Empty;
    }

    public void StopTimers()
    {
        _pollTimer?.Stop();
        _osdTimer?.Stop();
    }

    public void Dispose()
    {
        if (_disposed)
            return;
        _disposed = true;
        if (Dispatcher.UIThread.CheckAccess())
        {
            _pollTimer?.Stop();
            _osdTimer?.Stop();
        }
        _backend.Dispose();
    }
}
