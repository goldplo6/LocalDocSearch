using System.Runtime.InteropServices;
using Avalonia;
using LocalDocSearch.Cli;

namespace LocalDocSearch.Desktop;

internal static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args is ["--cli", ..])
            return SearchCommand.RunAsync(args[1..], "DocSearch.exe --cli").GetAwaiter().GetResult();

        // A console apphost lets Windows shells wait for CLI runs and capture their output.
        if (OperatingSystem.IsWindows())
            FreeConsole();

        return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }

    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>()
        .UsePlatformDetect()
        .LogToTrace();

    [DllImport("kernel32.dll", ExactSpelling = true)]
    private static extern int FreeConsole();
}
