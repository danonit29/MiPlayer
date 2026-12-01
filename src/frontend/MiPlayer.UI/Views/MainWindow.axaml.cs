using System.ComponentModel;
using Avalonia;
using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using Avalonia.Platform.Storage;
using Avalonia.Threading;
using MiPlayer.UI.Models;
using MiPlayer.UI.ViewModels;

namespace MiPlayer.UI.Views;

public partial class MainWindow : Window
{
    private readonly MainWindowViewModel _viewModel;
    private OverlayHudWindow? _overlayHud;
    private readonly DispatcherTimer _hudHideTimer;
    private WindowState _previousWindowState = WindowState.Normal;
    private double _normalWidth = 1220;
    private double _normalHeight = 750;
    private bool _isShuttingDown;
    private bool _isClosingConfirmed;

    public MainWindow()
    {
        InitializeComponent();

        _viewModel = new MainWindowViewModel();
        DataContext = _viewModel;

        _hudHideTimer = new DispatcherTimer(TimeSpan.FromSeconds(2.5), DispatcherPriority.Background, (_, _) =>
        {
            if (_viewModel.IsFullscreen && _overlayHud is { IsVisible: true, IsPointerOver: false })
            {
                _overlayHud.Hide();
            }
            _hudHideTimer?.Stop();
        });

        VideoHost.HandleReady += (_, hwnd) => _viewModel.AttachVideoHwnd(hwnd);
        VideoHost.HandleDestroyed += (_, _) => _viewModel.AttachVideoHwnd(nint.Zero);

        SeekSlider.AddHandler(PointerPressedEvent, (_, _) => _viewModel.IsUserSeeking = true, RoutingStrategies.Tunnel);
        SeekSlider.AddHandler(PointerReleasedEvent, (_, _) => _viewModel.CommitUserSeek(SeekSlider.Value), RoutingStrategies.Tunnel);

        AddHandler(DragDrop.DragOverEvent, OnWindowDragOver);
        AddHandler(DragDrop.DropEvent, OnWindowDrop);
        AddHandler(KeyDownEvent, OnWindowPreviewKeyDown, RoutingStrategies.Tunnel);

        _viewModel.PropertyChanged += OnViewModelPropertyChanged;
        PositionChanged += (_, _) => RepositionFullscreenHud();
        SizeChanged += (_, _) => RepositionFullscreenHud();
    }

    private void OnViewModelPropertyChanged(object? sender, PropertyChangedEventArgs e)
    {
        if (e.PropertyName == nameof(MainWindowViewModel.IsFullscreen))
        {
            ApplyFullscreenTransition(_viewModel.IsFullscreen);
        }
        else if (e.PropertyName == nameof(MainWindowViewModel.IsMiniPlayer))
        {
            ApplyMiniPlayerTransition(_viewModel.IsMiniPlayer);
        }
    }

    private void ApplyFullscreenTransition(bool fullscreen)
    {
        if (fullscreen)
        {
            _previousWindowState = WindowState == WindowState.FullScreen ? WindowState.Normal : WindowState;
            WindowState = WindowState.FullScreen;
            WakeFullscreenHud();
        }
        else
        {
            _hudHideTimer.Stop();
            _overlayHud?.Hide();
            WindowState = _previousWindowState;
        }
    }

    private void ApplyMiniPlayerTransition(bool mini)
    {
        if (mini)
        {
            if (WindowState == WindowState.Normal)
            {
                _normalWidth = Bounds.Width > 500 ? Bounds.Width : 1220;
                _normalHeight = Bounds.Height > 400 ? Bounds.Height : 750;
            }
            WindowState = WindowState.Normal;
            MinWidth = 360;
            MinHeight = 230;
            Width = 480;
            Height = 300;
        }
        else
        {
            MinWidth = 860;
            MinHeight = 560;
            Width = _normalWidth;
            Height = _normalHeight;
        }
    }

    private OverlayHudWindow EnsureOverlayHud()
    {
        if (_overlayHud is null)
        {
            _overlayHud = new OverlayHudWindow { DataContext = _viewModel };
            _overlayHud.UserInteracted += (_, _) => WakeFullscreenHud();
        }
        return _overlayHud;
    }

    private void WakeFullscreenHud()
    {
        if (!_viewModel.IsFullscreen)
            return;

        var hud = EnsureOverlayHud();
        RepositionFullscreenHud();
        if (!hud.IsVisible)
            hud.Show(this);

        _hudHideTimer.Stop();
        _hudHideTimer.Start();
    }

    private void RepositionFullscreenHud()
    {
        if (!_viewModel.IsFullscreen || _overlayHud is null)
            return;

        var screen = Screens.ScreenFromWindow(this) ?? Screens.Primary;
        if (screen is null)
            return;

        double scale = screen.Scaling;
        PixelRect bounds = screen.Bounds;
        double hudDipWidth = _overlayHud.Bounds.Width > 10 ? _overlayHud.Bounds.Width : _overlayHud.Width;
        double hudDipHeight = _overlayHud.Bounds.Height > 10 ? _overlayHud.Bounds.Height : _overlayHud.Height;
        int hudPixelWidth = (int)(hudDipWidth * scale);
        int hudPixelHeight = (int)(hudDipHeight * scale);
        int bottomMargin = (int)(26 * scale);

        int x = bounds.X + (bounds.Width - hudPixelWidth) / 2;
        int y = bounds.Y + bounds.Height - hudPixelHeight - bottomMargin;
        _overlayHud.Position = new PixelPoint(x, y);
    }

    private void OnTitleBarPointerPressed(object? sender, PointerPressedEventArgs e)
    {
        if (e.GetCurrentPoint(this).Properties.IsLeftButtonPressed)
        {
            if (e.ClickCount == 2)
            {
                WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;
            }
            else
            {
                BeginMoveDrag(e);
            }
        }
    }

    private void OnMinimizeClick(object? sender, RoutedEventArgs e) => WindowState = WindowState.Minimized;

    private void OnMaximizeClick(object? sender, RoutedEventArgs e) =>
        WindowState = WindowState == WindowState.Maximized ? WindowState.Normal : WindowState.Maximized;

    private void OnCloseClick(object? sender, RoutedEventArgs e) => Close();

    private void OnViewportPointerPressed(object? sender, PointerPressedEventArgs e)
    {
        if (e.ClickCount == 2 && _viewModel.HasActiveMedia)
        {
            _viewModel.ToggleFullscreenCommand.Execute(null);
            e.Handled = true;
            return;
        }
        if (_viewModel.IsFullscreen)
        {
            WakeFullscreenHud();
        }
    }

    private void OnViewportPointerMoved(object? sender, PointerEventArgs e)
    {
        if (_viewModel.IsFullscreen)
            WakeFullscreenHud();
    }

    private void OnViewportPointerWheelChanged(object? sender, PointerWheelEventArgs e)
    {
        _viewModel.AdjustVolumeBy(e.Delta.Y > 0 ? 5 : -5);
        e.Handled = true;
    }

    private void OnWindowPreviewKeyDown(object? sender, KeyEventArgs e)
    {
        // Keep normal text editing and cursor navigation inside search/input boxes
        if (e.Source is TextBox)
            return;

        if (e.KeyModifiers.HasFlag(KeyModifiers.Control))
        {
            switch (e.Key)
            {
                case Key.O:
                    _ = OpenFilesAsync(addToQueueOnly: false);
                    e.Handled = true;
                    return;
                case Key.U:
                    _ = OpenNetworkUrlAsync();
                    e.Handled = true;
                    return;
                case Key.P:
                    _viewModel.ToggleSidebarCommand.Execute(null);
                    e.Handled = true;
                    return;
                case Key.S:
                    _viewModel.TakeSnapshotCommand.Execute(null);
                    e.Handled = true;
                    return;
                case Key.T:
                    _viewModel.ToggleAlwaysOnTopCommand.Execute(null);
                    e.Handled = true;
                    return;
                case Key.Left:
                    _viewModel.AdjustSeekBySeconds(-30);
                    e.Handled = true;
                    return;
                case Key.Right:
                    _viewModel.AdjustSeekBySeconds(30);
                    e.Handled = true;
                    return;
            }
        }

        switch (e.Key)
        {
            case Key.Space:
                _viewModel.TogglePlayPauseCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.Left:
                _viewModel.AdjustSeekBySeconds(-10);
                e.Handled = true;
                break;
            case Key.Right:
                _viewModel.AdjustSeekBySeconds(10);
                e.Handled = true;
                break;
            case Key.Up:
                _viewModel.AdjustVolumeBy(5);
                e.Handled = true;
                break;
            case Key.Down:
                _viewModel.AdjustVolumeBy(-5);
                e.Handled = true;
                break;
            case Key.M:
                _viewModel.ToggleMuteCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.F:
            case Key.F11:
                _viewModel.ToggleFullscreenCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.T:
                _viewModel.ToggleTheaterModeCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.S:
                _viewModel.CycleSubtitleTrackCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.A:
                _viewModel.CycleAudioTrackCommand.Execute(null);
                e.Handled = true;
                break;
            case Key.Escape when _viewModel.IsFullscreen:
                _viewModel.IsFullscreen = false;
                e.Handled = true;
                break;
            case Key.G:
                _viewModel.AdjustSubtitleDelayCommand.Execute(-50);
                e.Handled = true;
                break;
            case Key.H:
                _viewModel.AdjustSubtitleDelayCommand.Execute(50);
                e.Handled = true;
                break;
        }
    }

    private void OnWindowDragOver(object? sender, DragEventArgs e)
    {
        e.DragEffects = e.DataTransfer.Contains(DataFormat.File) ? DragDropEffects.Copy : DragDropEffects.None;
    }

    private void OnWindowDrop(object? sender, DragEventArgs e)
    {
        if (!e.DataTransfer.Contains(DataFormat.File))
            return;

        var files = e.DataTransfer.TryGetFiles();
        if (files is null)
            return;

        var paths = files
            .Select(f => f.TryGetLocalPath())
            .Where(p => !string.IsNullOrWhiteSpace(p))
            .Cast<string>()
            .ToList();

        if (paths.Count > 0)
            _viewModel.OpenMediaFiles(paths);
    }

    private void OnOpenFileClick(object? sender, RoutedEventArgs e) => _ = OpenFilesAsync(addToQueueOnly: false);
    private void OnAddToPlaylistClick(object? sender, RoutedEventArgs e) => _ = OpenFilesAsync(addToQueueOnly: true);
    private void OnOpenUrlClick(object? sender, RoutedEventArgs e) => _ = OpenNetworkUrlAsync();
    private void OnOpenSubtitleClick(object? sender, RoutedEventArgs e) => _ = OpenSubtitleAsync();
    private void OnSavePlaylistM3uClick(object? sender, RoutedEventArgs e) => _ = SavePlaylistM3uAsync();

    private void OnPlaylistDoubleTapped(object? sender, TappedEventArgs e)
    {
        if (PlaylistListBox.SelectedItem is PlaylistItemDto item)
        {
            _viewModel.PlayPlaylistItemCommand.Execute(item);
        }
    }

    private async Task OpenFilesAsync(bool addToQueueOnly)
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = addToQueueOnly ? "Thêm vào Danh sách phát" : "Mở Media hoặc Playlist",
            AllowMultiple = true,
            FileTypeFilter =
            [
                new FilePickerFileType("Media & Playlist")
                {
                    Patterns =
                    [
                        "*.mp4", "*.mkv", "*.avi", "*.mov", "*.webm", "*.flv", "*.ts", "*.wmv",
                        "*.mp3", "*.flac", "*.wav", "*.aac", "*.ogg", "*.opus", "*.m4a",
                        "*.m3u", "*.m3u8"
                    ]
                },
                FilePickerFileTypes.All
            ]
        });

        var paths = files
            .Select(f => f.TryGetLocalPath())
            .Where(p => !string.IsNullOrWhiteSpace(p))
            .Cast<string>()
            .ToList();

        if (paths.Count == 0)
            return;

        if (addToQueueOnly && _viewModel.HasActiveMedia)
            _viewModel.EnqueueMediaFiles(paths);
        else
            _viewModel.OpenMediaFiles(paths);
    }

    private async Task SavePlaylistM3uAsync()
    {
        var file = await StorageProvider.SaveFilePickerAsync(new FilePickerSaveOptions
        {
            Title = "Lưu danh sách phát M3U8",
            SuggestedFileName = "MiPlayer_Playlist.m3u8",
            DefaultExtension = "m3u8"
        });

        string? path = file?.TryGetLocalPath();
        if (!string.IsNullOrWhiteSpace(path))
            _viewModel.SavePlaylistM3u(path);
    }

    private async Task OpenNetworkUrlAsync()
    {
        var dlg = new OpenUrlDialog();
        bool confirmed = await dlg.ShowDialog<bool>(this);
        if (confirmed && !string.IsNullOrWhiteSpace(dlg.ResultUrl))
            _viewModel.OpenUriAndPlay(dlg.ResultUrl, addToPlaylist: true);
    }

    private async Task OpenSubtitleAsync()
    {
        var files = await StorageProvider.OpenFilePickerAsync(new FilePickerOpenOptions
        {
            Title = "Chọn tệp phụ đề (.srt / .vtt)",
            AllowMultiple = false,
            FileTypeFilter =
            [
                new FilePickerFileType("Subtitle Files")
                {
                    Patterns = ["*.srt", "*.vtt", "*.ass", "*.ssa"]
                },
                FilePickerFileTypes.All
            ]
        });

        string? path = files.FirstOrDefault()?.TryGetLocalPath();
        if (!string.IsNullOrWhiteSpace(path))
            _viewModel.LoadSubtitleFromPath(path);
    }

    protected override void OnClosing(WindowClosingEventArgs e)
    {
        if (_isClosingConfirmed)
        {
            base.OnClosing(e);
            return;
        }

        _hudHideTimer.Stop();
        _viewModel.StopTimers();
        _overlayHud?.Close();

        if (_viewModel.HasActiveMedia && !_isShuttingDown)
        {
            _isShuttingDown = true;
            e.Cancel = true;
            Task.Run(() => _viewModel.Dispose()).ContinueWith(_ =>
            {
                Dispatcher.UIThread.Post(() =>
                {
                    _isClosingConfirmed = true;
                    Close();
                });
            }, TaskScheduler.Default);
            return;
        }

        if (!_isShuttingDown)
        {
            _isShuttingDown = true;
            _viewModel.Dispose();
        }

        base.OnClosing(e);
    }
}
