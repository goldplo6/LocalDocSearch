namespace LocalDocSearch.Cli;

internal static class Program
{
    public static Task<int> Main(string[] args) =>
        SearchCommand.RunAsync(args is ["--cli", ..] ? args[1..] : args, "docsearch [--cli]");
}
