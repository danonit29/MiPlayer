using Avalonia.Controls;
using Avalonia.Input;
using Avalonia.Interactivity;
using MiPlayer.UI.ViewModels;

namespace MiPlayer.UI.Views;

/// <summary>
/// Transparent top-level HUD window rendered over NativeControlHost during Fullscreen mode,
/// solving the Win32 Airspace issue cleanly so controls remain crisp and clickable above GPU video.
/// </summary>
public partial class OverlayHudWindow : Window
{
    public event EventHandler? UserInteracted;

    public OverlayHudWindow()
    {
        InitializeComponent();

        OverlaySeekSlider.AddHandler(PointerPressedEvent, (_, _) =>
        {
            UserInteracted?.Invoke(this, EventArgs.Empty);
            if (DataContext is MainWindowViewModel vm)
                vm.IsUserSeeking = true;
        }, RoutingStrategies.Tunnel);

        OverlaySeekSlider.AddHandler(PointerReleasedEvent, (_, _) =>
        {
            UserInteracted?.Invoke(this, EventArgs.Empty);
            if (DataContext is MainWindowViewModel vm)
                vm.CommitUserSeek(OverlaySeekSlider.Value);
        }, RoutingStrategies.Tunnel);

        PointerMoved += (_, _) => UserInteracted?.Invoke(this, EventArgs.Empty);
        PointerPressed += (_, _) => UserInteracted?.Invoke(this, EventArgs.Empty);
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        base.OnKeyDown(e);
        if (DataContext is MainWindowViewModel vm && e.Key is Key.Escape or Key.F11 or Key.F)
        {
            vm.IsFullscreen = false;
            e.Handled = true;
        }
    }
}
