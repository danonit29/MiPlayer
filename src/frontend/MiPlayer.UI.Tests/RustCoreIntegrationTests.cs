using Avalonia;
using Avalonia.Controls;
using Avalonia.Headless;
using Avalonia.Headless.XUnit;
using MiPlayer.UI.Services;
using MiPlayer.UI.Views;
using Xunit;

[assembly: AvaloniaTestApplication(typeof(MiPlayer.UI.Tests.TestAppBuilder))]

namespace MiPlayer.UI.Tests;

public static class TestAppBuilder
{
    public static AppBuilder BuildAvaloniaApp() =>
        AppBuilder.Configure<App>()
            .UseHeadless(new AvaloniaHeadlessPlatformOptions());
}

public sealed class RustCoreIntegrationTests
{
    [Fact]
    public void RustBackend_CreatesLoadsLibVlcAndParsesM3uPlaylist()
    {
        using var backend = new RustMiPlayerBackend();
        Assert.True(backend.IsEngineReady, $"LibVLC engine should load cleanly: {backend.GetLastError()}");
        Assert.False(string.IsNullOrWhiteSpace(backend.EngineVersion));

        string tempM3u = Path.Combine(Path.GetTempPath(), $"miplayer_test_{Guid.NewGuid():N}.m3u8");
        try
        {
            File.WriteAllText(tempM3u, "#EXTM3U\n#EXTINF:90,Demo Clip\nhttps://example.com/demo.mp4\n");
            int rc = backend.PlaylistLoadM3u(tempM3u);
            Assert.Equal(0, rc);

            var list = backend.GetPlaylist();
            Assert.Single(list);
            Assert.Equal("Demo Clip", list[0].Title);
            Assert.Equal(90_000, list[0].DurationMs);
        }
        finally
        {
            if (File.Exists(tempM3u))
                File.Delete(tempM3u);
        }
    }

    [AvaloniaFact]
    public void MainWindow_DesktopLayout_RendersWithoutOverlapOrExceptions()
    {
        var window = new MainWindow();
        try
        {
            window.Show();
            window.UpdateLayout();

            Assert.True(window.Bounds.Width >= 860, "MainWindow width should respect MinWidth");
            Assert.True(window.Bounds.Height >= 560, "MainWindow height should respect MinHeight");

            var viewport = window.FindControl<Grid>("ViewportContainer");
            var seekSlider = window.FindControl<Slider>("SeekSlider");
            Assert.NotNull(viewport);
            Assert.NotNull(seekSlider);
            Assert.True(viewport!.Bounds.Width > 400, "Viewport should occupy sufficient desktop width");
            Assert.True(viewport.Bounds.Height > 300, "Viewport should occupy sufficient desktop height");
            Assert.True(seekSlider!.Bounds.Width > 300, "SeekSlider should stretch across bottom dock");
        }
        finally
        {
            window.Close();
        }
    }
}
