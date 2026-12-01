using System.Collections.ObjectModel;
using Avalonia.Threading;
using CommunityToolkit.Mvvm.ComponentModel;
using CommunityToolkit.Mvvm.Input;
using MiPlayer.UI.Interop;
using MiPlayer.UI.Models;
using MiPlayer.UI.Services;

namespace MiPlayer.UI.ViewModels;

/// <summary>
/// Central MVVM ViewModel implementing Cinematic Dark Design controls,
/// 4 Display Modes (Normal, Theater, Fullscreen, Mini/PiP), 4-State UI Contract,
/// A-B Repeat, Real-time Video Adjustments, Playlist Search/Sort, and Rich OSD.
/// </summary>
public sealed partial class MainWindowViewModel : ObservableObject, IDisposable
{
    private readonly IMiPlayerBackend _backend;
    private readonly DispatcherTimer? _pollTimer;
    private readonly DispatcherTimer? _osdTimer;
    private readonly List<PlaylistItemDto> _allPlaylistItems = [];
    private bool _isUpdatingFromEngine;
    private int _lastPlaylistCount = -1;
    private int _lastPlaylistIndex = -2;
    private long _lastTracksProbeMs = -5000;
    private long _lastDurationMs;
    private float _appliedSpeed = 1.0f;
    private string _appliedAspectRatio = "default";
    private int _appliedEqualizer = -1;
    private bool _sortAscending = true;
    private readonly bool _requireHwndHandshake;
    private nint _attachedHwnd;
    private (string Uri, bool AddToPlaylist)? _pendingStart;
    private string? _lastStoppedUri;
    private long _lastStoppedTimeMs;
    private long? _pendingResumeSeekMs;
    private bool _disposed;

    public MainWindowViewModel() : this(new RustMiPlayerBackend(), startTimers: true)
    {
    }

    public MainWindowViewModel(IMiPlayerBackend backend, bool startTimers = true)
    {
        _backend = backend ?? throw new ArgumentNullException(nameof(backend));
        _requireHwndHandshake = startTimers;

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
            new OptionItem<string>("Gốc (Mặc định)", "default"),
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
                ? $"Rust Core • LibVLC {_backend.EngineVersion}"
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

            _osdTimer = new DispatcherTimer(TimeSpan.FromSeconds(1.8), DispatcherPriority.Background, (_, _) =>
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

    [ObservableProperty] private bool _engineReady;
    [ObservableProperty] private string _engineBadge = "MiPlayer Engine";
    [ObservableProperty] private string _currentTitle = "MiPlayer";
    [ObservableProperty] private string _currentUri = string.Empty;
    [ObservableProperty] private PlaybackState _playerState = PlaybackState.Idle;
    [ObservableProperty] private string _statusLabel = "Sẵn sàng";
    [ObservableProperty] private bool _isPlaying;
    [ObservableProperty] private bool _isLoading;
    [ObservableProperty] private bool _hasError;
    [ObservableProperty] private string _errorMessage = string.Empty;
    [ObservableProperty] private bool _hasActiveMedia;
    [ObservableProperty] private bool _hasVideo;
    [ObservableProperty] private bool _isVideoHostActive;
    [ObservableProperty] private double _seekPosition;
    [ObservableProperty] private bool _isUserSeeking;
    [ObservableProperty] private string _elapsedText = "00:00";
    [ObservableProperty] private string _durationText = "00:00";
    [ObservableProperty] private string _rightTimeText = "00:00";
    [ObservableProperty] private bool _showRemainingTime;
    [ObservableProperty] private double _bufferingProgress;
    [ObservableProperty] private int _volume = 100;
    [ObservableProperty] private bool _isMuted;
    [ObservableProperty] private string _resolutionBadge = "Sẵn sàng";

    // Display Mode Properties (Normal, Theater, Fullscreen, Mini/PiP)
    [ObservableProperty] private bool _isSidebarOpen = true;
    [ObservableProperty] private bool _isTheaterMode;
    [ObservableProperty] private bool _isFullscreen;
    [ObservableProperty] private bool _isMiniPlayer;
    [ObservableProperty] private bool _isAlwaysOnTop;

    // Playlist Controls & Search
    [ObservableProperty] private RepeatMode _repeatMode = RepeatMode.None;
    [ObservableProperty] private bool _isShuffle;
    [ObservableProperty] private string _playlistSearchQuery = string.Empty;
    [ObservableProperty] private int _totalPlaylistCount;

    // A-B Repeat
    [ObservableProperty] private long? _repeatPointAMs;
    [ObservableProperty] private long? _repeatPointBMs;

    // Subtitle & Audio Adjustments
    [ObservableProperty] private long _subtitleDelayMs;
    [ObservableProperty] private string _activeSubtitlePreview = string.Empty;

    // Video Adjustments (Quick Settings Flyout)
    [ObservableProperty] private double _videoBrightness = 1.0;
    [ObservableProperty] private double _videoContrast = 1.0;
    [ObservableProperty] private double _videoSaturation = 1.0;
    [ObservableProperty] private double _videoGamma = 1.0;

    // Rich OSD Card (Ảnh 11)
    [ObservableProperty] private string _osdValue = string.Empty;
    [ObservableProperty] private string _osdSubtitle = string.Empty;
    [ObservableProperty] private string _osdIconData = "M8 5v14l11-7z";
    [ObservableProperty] private bool _isOsdVisible;

    [ObservableProperty] private OptionItem<float>? _selectedSpeed;
    [ObservableProperty] private OptionItem<string>? _selectedAspectRatio;
    [ObservableProperty] private OptionItem<int>? _selectedEqualizer;
    [ObservableProperty] private TrackInfoDto? _selectedAudioTrack;
    [ObservableProperty] private TrackInfoDto? _selectedSubtitleTrack;

    // Derived 4-State UI Visibility & Layout Helpers
    public bool IsWelcomeVisible => !HasActiveMedia && !IsLoading;
    public bool IsAudioOnlyVisible => HasActiveMedia && !HasVideo && !IsLoading;
    public bool IsPlaylistEmpty => PlaylistItems.Count == 0;
    public bool IsRecentEmpty => RecentItems.Count == 0;
    public bool ShowTitleBar => !IsFullscreen && !IsMiniPlayer;
    public bool ShowSidebar => IsSidebarOpen && !IsTheaterMode && !IsFullscreen && !IsMiniPlayer;
    public bool EffectiveTopmost => IsAlwaysOnTop || IsMiniPlayer;
    public string WindowTitle => HasActiveMedia && !string.IsNullOrWhiteSpace(CurrentTitle) && CurrentTitle != "MiPlayer"
        ? $"{CurrentTitle} — MiPlayer"
        : "MiPlayer";
    public string PlaylistHeaderBadge => TotalPlaylistCount > 0 ? $"{TotalPlaylistCount} video" : "Trống";
    public string MuteIcon => (IsMuted || Volume == 0) ? "🔇" : Volume < 50 ? "🔉" : "🔊";
    public string RepeatLabel => RepeatMode switch
    {
        RepeatMode.One => "Lặp 1",
        RepeatMode.All => "Lặp tất",
        _ => "Không lặp"
    };
    public string ShuffleLabel => IsShuffle ? "Đang xáo" : "Tuần tự";
    public string AbRepeatLabel => (RepeatPointAMs, RepeatPointBMs) switch
    {
        (null, null) => "A-B: Tắt",
        (not null, null) => $"A: {FormatDuration(RepeatPointAMs.Value)} → B?",
        (not null, not null) => $"Lặp {FormatDuration(RepeatPointAMs.Value)}–{FormatDuration(RepeatPointBMs.Value)}",
        _ => "A-B: Tắt"
    };
    public string BrightnessDisplay => $"{VideoBrightness * 100:0}%";
    public string ContrastDisplay => $"{VideoContrast * 100:0}%";
    public string SaturationDisplay => $"{VideoSaturation * 100:0}%";
    public string GammaDisplay => $"{VideoGamma * 100:0}%";

    partial void OnCurrentTitleChanged(string value) => OnPropertyChanged(nameof(WindowTitle));
    partial void OnTotalPlaylistCountChanged(int value) => OnPropertyChanged(nameof(PlaylistHeaderBadge));
    partial void OnPlaylistSearchQueryChanged(string value) => ApplyPlaylistFilter();
    partial void OnRepeatPointAMsChanged(long? value) => OnPropertyChanged(nameof(AbRepeatLabel));
    partial void OnRepeatPointBMsChanged(long? value) => OnPropertyChanged(nameof(AbRepeatLabel));

    partial void OnHasActiveMediaChanged(bool value)
    {
        OnPropertyChanged(nameof(IsWelcomeVisible));
        OnPropertyChanged(nameof(IsAudioOnlyVisible));
        OnPropertyChanged(nameof(WindowTitle));
    }

    partial void OnHasVideoChanged(bool value) => OnPropertyChanged(nameof(IsAudioOnlyVisible));

    partial void OnIsLoadingChanged(bool value)
    {
        OnPropertyChanged(nameof(IsWelcomeVisible));
        OnPropertyChanged(nameof(IsAudioOnlyVisible));
    }

    partial void OnIsSidebarOpenChanged(bool value) => OnPropertyChanged(nameof(ShowSidebar));
    partial void OnIsTheaterModeChanged(bool value) => OnPropertyChanged(nameof(ShowSidebar));
    partial void OnIsFullscreenChanged(bool value)
    {
        OnPropertyChanged(nameof(ShowSidebar));
        OnPropertyChanged(nameof(ShowTitleBar));
    }
    partial void OnIsMiniPlayerChanged(bool value)
    {
        OnPropertyChanged(nameof(ShowSidebar));
        OnPropertyChanged(nameof(ShowTitleBar));
        OnPropertyChanged(nameof(EffectiveTopmost));
    }
    partial void OnIsAlwaysOnTopChanged(bool value) => OnPropertyChanged(nameof(EffectiveTopmost));

    partial void OnIsMutedChanged(bool value) => OnPropertyChanged(nameof(MuteIcon));

    partial void OnVolumeChanged(int value)
    {
        OnPropertyChanged(nameof(MuteIcon));
        if (!_isUpdatingFromEngine)
        {
            _backend.SetVolume(value);
            ShowOsd($"{value}%", "Âm lượng", "M3 9v6h4l5 5V4L7 9H3zm13.5 3c0-1.77-1.02-3.29-2.5-4.03v8.05c1.48-.73 2.5-2.25 2.5-4.02z");
        }
    }

    partial void OnRepeatModeChanged(RepeatMode value) => OnPropertyChanged(nameof(RepeatLabel));
    partial void OnIsShuffleChanged(bool value) => OnPropertyChanged(nameof(ShuffleLabel));

    partial void OnVideoBrightnessChanged(double value)
    {
        OnPropertyChanged(nameof(BrightnessDisplay));
        PushVideoAdjustments();
    }
    partial void OnVideoContrastChanged(double value)
    {
        OnPropertyChanged(nameof(ContrastDisplay));
        PushVideoAdjustments();
    }
    partial void OnVideoSaturationChanged(double value)
    {
        OnPropertyChanged(nameof(SaturationDisplay));
        PushVideoAdjustments();
    }
    partial void OnVideoGammaChanged(double value)
    {
        OnPropertyChanged(nameof(GammaDisplay));
        PushVideoAdjustments();
    }

    private void PushVideoAdjustments()
    {
        if (_isUpdatingFromEngine)
            return;
        bool nonDefault = Math.Abs(VideoBrightness - 1.0) > 0.01
                          || Math.Abs(VideoContrast - 1.0) > 0.01
                          || Math.Abs(VideoSaturation - 1.0) > 0.01
                          || Math.Abs(VideoGamma - 1.0) > 0.01;
        _backend.SetVideoAdjust(nonDefault, (float)VideoContrast, (float)VideoBrightness, (float)VideoSaturation, (float)VideoGamma);
    }

    partial void OnSelectedSpeedChanged(OptionItem<float>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && Math.Abs(value.Value - _appliedSpeed) > 0.001f)
        {
            _appliedSpeed = value.Value;
            _backend.SetRate(value.Value);
            ShowOsd(value.Label, "Tốc độ phát", "M20.38 8.57l-1.23 1.85a8 8 0 0 1-.22 7.58H5.07A8 8 0 0 1 15.58 6.85l1.85-1.23A10 10 0 0 0 3.35 19a2 2 0 0 0 1.72 1h13.85a2 2 0 0 0 1.74-1 10 10 0 0 0-.27-10.44z");
        }
    }

    partial void OnSelectedAspectRatioChanged(OptionItem<string>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && value.Value != _appliedAspectRatio)
        {
            _appliedAspectRatio = value.Value;
            _backend.SetAspectRatio(value.Value);
            ShowOsd(value.Label, "Tỷ lệ khung hình", "M19 12h-2v3h-3v2h5v-5zM7 9h3V7H5v5h2V9zm14-6H3c-1.1 0-2 .9-2 2v14c0 1.1.9 2 2 2h18c1.1 0 2-.9 2-2V5c0-1.1-.9-2-2-2z");
        }
    }

    partial void OnSelectedEqualizerChanged(OptionItem<int>? value)
    {
        if (value is not null && !_isUpdatingFromEngine && value.Value != _appliedEqualizer)
        {
            _appliedEqualizer = value.Value;
            _backend.SetEqualizerPreset(value.Value);
            ShowOsd(value.Label, "Equalizer", "M10 20h4V4h-4v16zm-6 0h4v-8H4v8zM16 9v11h4V9h-4z");
        }
    }

    partial void OnSelectedAudioTrackChanged(TrackInfoDto? value)
    {
        if (value is not null && !_isUpdatingFromEngine)
            _backend.SetAudioTrack(value.Id);
    }

    partial void OnSelectedSubtitleTrackChanged(TrackInfoDto? value)
    {
        if (value is not null && !_isUpdatingFromEngine)
            _backend.SetSubtitleTrack(value.Id);
    }

    public void AttachVideoHwnd(nint hwnd)
    {
        _attachedHwnd = hwnd;
        _backend.SetVideoHwnd(hwnd);

        if (hwnd != nint.Zero && _pendingStart is { } pending)
        {
            _pendingStart = null;
            ExecuteOpenUriOnBackend(pending.Uri, pending.AddToPlaylist);
        }
    }

    public void ShowOsd(string value, string subtitle = "", string iconData = "M8 5v14l11-7z")
    {
        OsdValue = value;
        OsdSubtitle = subtitle;
        OsdIconData = iconData;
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
        ShowOsd($"+{_allPlaylistItems.Count}", "Danh sách phát");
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
            else if (firstMediaToPlay is null)
            {
                firstMediaToPlay = path;
            }
            else
            {
                _backend.PlaylistAdd(path, null);
            }
        }

        if (firstMediaToPlay is not null)
        {
            OpenUriAndPlay(firstMediaToPlay, addToPlaylist: true);
        }
        else
        {
            RefreshPlaylistFromRust();
            if (_allPlaylistItems.Count > 0 && !HasActiveMedia)
                PlayPlaylistIndex(0);
        }
    }

    public void OpenUriAndPlay(string uri, bool addToPlaylist = true)
    {
        if (string.IsNullOrWhiteSpace(uri))
            return;

        HasError = false;
        ErrorMessage = string.Empty;
        RepeatPointAMs = null;
        RepeatPointBMs = null;
        CurrentUri = uri;
        CurrentTitle = Path.GetFileName(uri);
        if (string.IsNullOrWhiteSpace(CurrentTitle))
            CurrentTitle = uri;

        IsLoading = true;
        HasActiveMedia = true;
        IsVideoHostActive = true;
        StatusLabel = "Đang mở...";

        if (_requireHwndHandshake && _attachedHwnd == nint.Zero)
        {
            _pendingStart = (uri, addToPlaylist);
            return;
        }

        ExecuteOpenUriOnBackend(uri, addToPlaylist);
    }

    private void ExecuteOpenUriOnBackend(string uri, bool addToPlaylist)
    {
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
            ShowOsd("Đang phát", CurrentTitle);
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
            ShowOsd(Path.GetFileName(path), "Đã nạp phụ đề");
            ProbeTracks();
        }
    }

    public bool SavePlaylistM3u(string outPath)
    {
        int rc = _backend.PlaylistSaveM3u(outPath);
        if (rc == 0)
        {
            ShowOsd("Đã lưu M3U", Path.GetFileName(outPath));
            return true;
        }
        HasError = true;
        ErrorMessage = _backend.GetLastError();
        return false;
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
        long maxMs = snap.DurationMs > 0 ? Math.Max(0, snap.DurationMs - 200) : long.MaxValue;
        long targetMs = Math.Clamp(snap.TimeMs + deltaSeconds * 1000L, 0, maxMs);
        _backend.SeekTimeMs(targetMs);
        string icon = deltaSeconds >= 0
            ? "M4 18l8.5-6L4 6v12zm9-12v12l8.5-6L13 6z"
            : "M11 18V6l-8.5 6 8.5 6zm.5-6l8.5 6V6l-8.5 6z";
        ShowOsd(deltaSeconds >= 0 ? $"+{deltaSeconds} giây" : $"{deltaSeconds} giây",
            deltaSeconds >= 0 ? "Tua nhanh" : "Tua lùi", icon);
    }

    public void AdjustVolumeBy(int delta) => Volume = Math.Clamp(Volume + delta, 0, 200);

    public void RefreshPlaylistFromRust()
    {
        var items = _backend.GetPlaylist();
        var snap = _backend.GetSnapshot();

        _allPlaylistItems.Clear();
        for (int i = 0; i < items.Count; i++)
        {
            items[i].IsCurrent = i == snap.PlaylistIndex;
            _allPlaylistItems.Add(items[i]);
        }

        _lastPlaylistCount = items.Count;
        _lastPlaylistIndex = snap.PlaylistIndex;
        TotalPlaylistCount = items.Count;
        ApplyPlaylistFilter();
    }

    private void ApplyPlaylistFilter()
    {
        IEnumerable<PlaylistItemDto> seq = _allPlaylistItems;
        if (!string.IsNullOrWhiteSpace(PlaylistSearchQuery))
        {
            string q = PlaylistSearchQuery.Trim();
            seq = seq.Where(x => x.Title.Contains(q, StringComparison.OrdinalIgnoreCase));
        }

        PlaylistItems.Clear();
        foreach (var item in seq)
            PlaylistItems.Add(item);
        OnPropertyChanged(nameof(IsPlaylistEmpty));
    }

    public void RefreshRecentMedia()
    {
        var recents = _backend.GetRecentMedia();
        RecentItems.Clear();
        foreach (var item in recents)
            RecentItems.Add(item);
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

            // Resume position after Stop -> Play
            if (IsPlaying && _pendingResumeSeekMs is { } resumeMs)
            {
                _pendingResumeSeekMs = null;
                _backend.SeekTimeMs(resumeMs);
                ShowOsd(FormatDuration(resumeMs), "Tiếp tục từ chỗ dừng");
            }

            // A-B Repeat enforcement
            if (IsPlaying && RepeatPointAMs.HasValue && RepeatPointBMs.HasValue
                && snap.TimeMs >= RepeatPointBMs.Value && RepeatPointBMs.Value > RepeatPointAMs.Value)
            {
                _backend.SeekTimeMs(RepeatPointAMs.Value);
            }

            if (!IsUserSeeking && snap.DurationMs > 0)
                SeekPosition = Math.Clamp(snap.Position, 0f, 1f);

            _lastDurationMs = snap.DurationMs;
            ElapsedText = FormatDuration(snap.TimeMs);
            DurationText = FormatDuration(snap.DurationMs);
            UpdateRightTimeDisplay(snap.TimeMs, snap.DurationMs);

            IsMuted = snap.IsMuted != 0;
            SubtitleDelayMs = snap.SubtitleDelayMs;
            RepeatMode = (RepeatMode)snap.RepeatMode;
            IsShuffle = snap.Shuffle != 0;

            ResolutionBadge = (snap.VideoWidth > 0 && snap.VideoHeight > 0)
                ? $"{snap.VideoWidth}×{snap.VideoHeight}"
                : HasActiveMedia ? "Audio" : "Sẵn sàng";

            if (snap.PlaylistCount != _lastPlaylistCount || snap.PlaylistIndex != _lastPlaylistIndex)
            {
                RefreshPlaylistFromRust();
                if (snap.PlaylistIndex >= 0 && snap.PlaylistIndex < _allPlaylistItems.Count)
                {
                    CurrentTitle = _allPlaylistItems[snap.PlaylistIndex].Title;
                    CurrentUri = _allPlaylistItems[snap.PlaylistIndex].Uri;
                }
            }
            else if (snap.DurationMs > 0
                     && snap.PlaylistIndex >= 0
                     && snap.PlaylistIndex < _allPlaylistItems.Count
                     && _allPlaylistItems[snap.PlaylistIndex].DurationMs <= 0)
            {
                RefreshPlaylistFromRust();
            }

            if (HasActiveMedia && snap.TimeMs - _lastTracksProbeMs > 2500)
            {
                _lastTracksProbeMs = snap.TimeMs;
                ProbeTracks();
            }

            ActiveSubtitlePreview = HasActiveMedia ? _backend.GetActiveSubtitleText() : string.Empty;
        }
        finally
        {
            _isUpdatingFromEngine = false;
        }
    }

    private void UpdateRightTimeDisplay(long timeMs, long durationMs)
    {
        if (ShowRemainingTime && durationMs > 0)
        {
            long rem = Math.Max(0, durationMs - timeMs);
            RightTimeText = "-" + FormatDuration(rem);
        }
        else
        {
            RightTimeText = FormatDuration(durationMs);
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
        if (!HasActiveMedia)
        {
            if (!string.IsNullOrWhiteSpace(CurrentUri)
                && CurrentUri == _lastStoppedUri
                && _lastStoppedTimeMs > 0)
            {
                _pendingResumeSeekMs = _lastStoppedTimeMs;
                _lastStoppedTimeMs = 0;
                OpenUriAndPlay(CurrentUri, addToPlaylist: false);
                return;
            }
            if (_allPlaylistItems.Count > 0)
            {
                PlayPlaylistIndex(0);
                return;
            }
        }
        _backend.TogglePlayPause();
    }

    [RelayCommand]
    private void Stop()
    {
        var snap = _backend.GetSnapshot();
        if (!string.IsNullOrWhiteSpace(CurrentUri)
            && snap.TimeMs > 500
            && (snap.DurationMs <= 0 || snap.TimeMs < snap.DurationMs - 1500))
        {
            _lastStoppedUri = CurrentUri;
            _lastStoppedTimeMs = snap.TimeMs;
        }
        else
        {
            _lastStoppedUri = null;
            _lastStoppedTimeMs = 0;
        }

        _pendingResumeSeekMs = null;
        _backend.Stop();
        RepeatPointAMs = null;
        RepeatPointBMs = null;
        HasActiveMedia = false;
        HasVideo = false;
        IsVideoHostActive = false;
        SeekPosition = 0;
        ElapsedText = "00:00";
        DurationText = "00:00";
        RightTimeText = "00:00";
        ActiveSubtitlePreview = string.Empty;
        StatusLabel = "Đã dừng";
    }

    [RelayCommand] private void NextTrack() { _backend.PlaylistNext(); RefreshPlaylistFromRust(); }
    [RelayCommand] private void PreviousTrack() { _backend.PlaylistPrev(); RefreshPlaylistFromRust(); }
    [RelayCommand] private void SeekBackward() => AdjustSeekBySeconds(-10);
    [RelayCommand] private void SeekForward() => AdjustSeekBySeconds(10);

    [RelayCommand]
    private void ToggleRemainingTime()
    {
        ShowRemainingTime = !ShowRemainingTime;
        UpdateRightTimeDisplay(_backend.GetSnapshot().TimeMs, _lastDurationMs);
    }

    [RelayCommand]
    private void ToggleMute()
    {
        bool next = !IsMuted;
        IsMuted = next;
        _backend.SetMute(next);
        ShowOsd(next ? "Tắt tiếng" : $"{Volume}%", next ? "Âm thanh" : "Âm lượng");
    }

    [RelayCommand]
    private void ToggleSidebar()
    {
        if (IsTheaterMode)
            IsTheaterMode = false;
        IsSidebarOpen = !IsSidebarOpen;
    }

    [RelayCommand]
    private void ToggleTheaterMode()
    {
        IsTheaterMode = !IsTheaterMode;
        if (IsTheaterMode) IsFullscreen = false;
        ShowOsd(IsTheaterMode ? "Rạp chiếu" : "Mặc định", "Chế độ hiển thị");
    }

    [RelayCommand]
    private void ToggleMiniPlayer()
    {
        IsMiniPlayer = !IsMiniPlayer;
        if (IsMiniPlayer) IsFullscreen = false;
        ShowOsd(IsMiniPlayer ? "Mini Player" : "Cửa sổ chuẩn", "Chế độ PiP");
    }

    [RelayCommand]
    private void ToggleAlwaysOnTop()
    {
        IsAlwaysOnTop = !IsAlwaysOnTop;
        ShowOsd(IsAlwaysOnTop ? "Đã ghim" : "Bỏ ghim", "Luôn nổi trên cùng");
    }

    [RelayCommand]
    private void ToggleFullscreen()
    {
        if (!IsFullscreen && IsMiniPlayer)
            IsMiniPlayer = false;
        IsFullscreen = !IsFullscreen;
    }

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
        ShowOsd(RepeatLabel, "Chế độ lặp");
    }

    [RelayCommand]
    private void ToggleShuffle()
    {
        bool next = !IsShuffle;
        IsShuffle = next;
        _backend.PlaylistSetShuffle(next);
        ShowOsd(ShuffleLabel, "Phát ngẫu nhiên");
    }

    [RelayCommand]
    private void CycleAbRepeat()
    {
        if (!HasActiveMedia)
            return;
        long nowMs = _backend.GetSnapshot().TimeMs;
        if (!RepeatPointAMs.HasValue)
        {
            RepeatPointAMs = nowMs;
            RepeatPointBMs = null;
            ShowOsd($"Điểm A: {FormatDuration(nowMs)}", "Lặp đoạn A-B");
        }
        else if (!RepeatPointBMs.HasValue)
        {
            if (nowMs > RepeatPointAMs.Value + 500)
            {
                RepeatPointBMs = nowMs;
                ShowOsd($"{FormatDuration(RepeatPointAMs.Value)} → {FormatDuration(nowMs)}", "Bắt đầu lặp A-B");
            }
            else
            {
                RepeatPointAMs = null;
                ShowOsd("Đã hủy A-B", "Điểm B phải sau điểm A");
            }
        }
        else
        {
            RepeatPointAMs = null;
            RepeatPointBMs = null;
            ShowOsd("Tắt A-B", "Lặp đoạn");
        }
    }

    [RelayCommand]
    private void SortPlaylist()
    {
        var sorted = _sortAscending
            ? _allPlaylistItems.OrderBy(i => i.Title, StringComparer.OrdinalIgnoreCase).ToList()
            : _allPlaylistItems.OrderByDescending(i => i.Title, StringComparer.OrdinalIgnoreCase).ToList();
        _sortAscending = !_sortAscending;

        PlaylistItems.Clear();
        foreach (var item in sorted)
            PlaylistItems.Add(item);
        ShowOsd(_sortAscending ? "Z → A" : "A → Z", "Sắp xếp danh sách");
    }

    [RelayCommand]
    private void PlayPlaylistItem(PlaylistItemDto? item)
    {
        if (item is null)
            return;
        int idx = _allPlaylistItems.FindIndex(x => x.Id == item.Id);
        if (idx >= 0)
            PlayPlaylistIndex(idx);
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
    private void RemovePlaylistItem(PlaylistItemDto? item)
    {
        if (item is null)
            return;
        int idx = _allPlaylistItems.FindIndex(x => x.Id == item.Id);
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
            OpenUriAndPlay(item.Uri, addToPlaylist: true);
    }

    [RelayCommand]
    private void AdjustSubtitleDelay(int deltaMs)
    {
        long next = deltaMs == 0 ? 0 : SubtitleDelayMs + deltaMs;
        SubtitleDelayMs = next;
        _backend.SetSubtitleDelayMs(next);
        ShowOsd($"{next:+#;-#;0} ms", "Độ trễ phụ đề");
    }

    [RelayCommand]
    private void CycleSubtitleTrack()
    {
        if (SubtitleTracks.Count == 0)
            return;
        int curIdx = SelectedSubtitleTrack is null ? -1 : SubtitleTracks.IndexOf(SelectedSubtitleTrack);
        int nextIdx = (curIdx + 1) % SubtitleTracks.Count;
        SelectedSubtitleTrack = SubtitleTracks[nextIdx];
        ShowOsd(SelectedSubtitleTrack.Name, "Kênh phụ đề");
    }

    [RelayCommand]
    private void CycleAudioTrack()
    {
        if (AudioTracks.Count == 0)
            return;
        int curIdx = SelectedAudioTrack is null ? -1 : AudioTracks.IndexOf(SelectedAudioTrack);
        int nextIdx = (curIdx + 1) % AudioTracks.Count;
        SelectedAudioTrack = AudioTracks[nextIdx];
        ShowOsd(SelectedAudioTrack.Name, "Kênh âm thanh");
    }

    [RelayCommand]
    private void ResetVideoAdjustments()
    {
        _isUpdatingFromEngine = true;
        try
        {
            VideoBrightness = 1.0;
            VideoContrast = 1.0;
            VideoSaturation = 1.0;
            VideoGamma = 1.0;
            SelectedAspectRatio = AspectRatioOptions[0];
            _appliedAspectRatio = "default";
        }
        finally
        {
            _isUpdatingFromEngine = false;
        }
        _backend.SetVideoAdjust(false, 1.0f, 1.0f, 1.0f, 1.0f);
        _backend.SetAspectRatio("default");
        ShowOsd("Mặc định", "Đã khôi phục hình ảnh");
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
        ShowOsd(rc == 0 ? "Đã chụp ảnh" : "Lỗi chụp ảnh", Path.GetFileName(outPath));
    }

    [RelayCommand]
    private void RetryLastMedia()
    {
        if (!string.IsNullOrWhiteSpace(CurrentUri))
            OpenUriAndPlay(CurrentUri, addToPlaylist: false);
        else
            DismissError();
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
