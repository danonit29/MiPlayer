using System.Runtime.InteropServices;
using Avalonia.Controls;
using Avalonia.Platform;

namespace MiPlayer.UI.Controls;

/// <summary>
/// Native hardware video viewport inheriting Avalonia NativeControlHost.
/// Exposes the platform native window handle (HWND on Windows) directly to the Rust Control Plane -> LibVLC Data Plane
/// for 100% zero-overhead GPU video rendering while disabling child Win32 input hit-testing so Avalonia receives mouse/keyboard events cleanly.
/// </summary>
public sealed partial class VlcVideoHost : NativeControlHost
{
    public nint NativeHandle { get; private set; }

    public event EventHandler<nint>? HandleReady;
    public event EventHandler? HandleDestroyed;

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool EnableWindow(nint hWnd, [MarshalAs(UnmanagedType.Bool)] bool bEnable);

    protected override IPlatformHandle CreateNativeControlCore(IPlatformHandle parent)
    {
        IPlatformHandle handle = base.CreateNativeControlCore(parent);
        NativeHandle = handle.Handle;

        if (OperatingSystem.IsWindows() && NativeHandle != nint.Zero)
        {
            // Disable Win32 mouse/keyboard hit-testing on the child HWND so double-clicks,
            // mouse wheel volume control, and drag-and-drop pass straight through to Avalonia's parent window.
            // Direct3D11/DXGI SwapChain rendering remains completely unaffected.
            EnableWindow(NativeHandle, false);
        }

        HandleReady?.Invoke(this, NativeHandle);
        return handle;
    }

    protected override void DestroyNativeControlCore(IPlatformHandle control)
    {
        NativeHandle = nint.Zero;
        HandleDestroyed?.Invoke(this, EventArgs.Empty);
        base.DestroyNativeControlCore(control);
    }
}
