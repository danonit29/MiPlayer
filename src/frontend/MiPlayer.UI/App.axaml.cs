using Avalonia;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Markup.Xaml;
using MiPlayer.UI.Views;

namespace MiPlayer.UI;

public partial class App : Application
{
    public override void Initialize()
    {
        AvaloniaXamlLoader.Load(this);
    }

    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime desktop)
        {
            var win = new MainWindow();
            desktop.MainWindow = win;

            if (desktop.Args is { Length: > 0 })
            {
                var files = desktop.Args.Where(a => !string.IsNullOrWhiteSpace(a)).ToList();
                if (files.Count > 0 && win.DataContext is ViewModels.MainWindowViewModel vm)
                {
                    win.Opened += (_, _) =>
                        Avalonia.Threading.Dispatcher.UIThread.Post(() => vm.OpenMediaFiles(files),
                            Avalonia.Threading.DispatcherPriority.Loaded);
                }
            }
        }

        base.OnFrameworkInitializationCompleted();
    }
}
