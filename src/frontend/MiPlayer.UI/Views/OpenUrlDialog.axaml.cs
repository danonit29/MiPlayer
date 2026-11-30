using Avalonia.Controls;
using Avalonia.Interactivity;

namespace MiPlayer.UI.Views;

public partial class OpenUrlDialog : Window
{
    public string? ResultUrl { get; private set; }

    public OpenUrlDialog()
    {
        InitializeComponent();
        Opened += (_, _) => UrlTextBox.Focus();
    }

    private void OnConfirmClick(object? sender, RoutedEventArgs e)
    {
        string text = UrlTextBox.Text?.Trim() ?? string.Empty;
        if (!string.IsNullOrWhiteSpace(text))
        {
            ResultUrl = text;
            Close(true);
        }
    }

    private void OnCancelClick(object? sender, RoutedEventArgs e)
    {
        ResultUrl = null;
        Close(false);
    }
}
