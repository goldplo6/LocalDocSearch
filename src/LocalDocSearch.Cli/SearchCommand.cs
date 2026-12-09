using System.Text.Json;
using System.Text.Json.Serialization;
using LocalDocSearch.Core;
using LocalDocSearch.Extractors;

namespace LocalDocSearch.Cli;

internal static class SearchCommand
{
    private const int SearchError = 2;
    private const int Interrupted = 130;

    private static readonly JsonSerializerOptions JsonOptions = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
        Converters = { new JsonStringEnumConverter<SourceKind>(JsonNamingPolicy.CamelCase) }
    };

    public static async Task<int> RunAsync(string[] args, string invocation)
    {
        var usage = $"用法：{invocation} --root <目录> --query <逻辑查询>";
        if (args is ["--help"])
        {
            Console.Error.WriteLine(usage);
            return 0;
        }

        var (root, query) = args switch
        {
            ["--root", var folder, "--query", var formula] => (folder, formula),
            ["--query", var formula, "--root", var folder] => (folder, formula),
            _ => ((string?)null, (string?)null)
        };
        if (string.IsNullOrWhiteSpace(root) || string.IsNullOrWhiteSpace(query))
        {
            Console.Error.WriteLine(usage);
            return SearchError;
        }

        var parsed = LogicalQueryParser.Parse(query);
        if (!parsed.Success)
        {
            Console.Error.WriteLine(parsed.Error);
            return SearchError;
        }

        var request = new SearchRequest(root, parsed.Terms, ContextCharacters: 0)
        {
            Expression = parsed.Expression
        };
        var engine = new TextSearchEngine(DocumentExtractorCatalog.CreateDefault());
        using var cancellation = new CancellationTokenSource();
        void OnCancel(object? sender, ConsoleCancelEventArgs e)
        {
            e.Cancel = true;
            cancellation.Cancel();
        }
        Console.CancelKeyPress += OnCancel;
        try
        {
            var summary = await engine.SearchAsync(request,
                results: new InlineProgress<FileResult>(WriteResult),
                issues: new InlineProgress<SearchIssue>(issue =>
                    Console.Error.WriteLine($"{issue.Severity} [{issue.Code}] {issue.Path}: {issue.Message}")),
                cancellationToken: cancellation.Token);

            if (summary.Status == SearchStatus.Completed)
                return summary.Progress.MatchedFiles > 0 ? 0 : 1;

            var diagnostics = summary.Diagnostics;
            var limit = diagnostics.LimitReason is { } reason ? $", limit={reason}" : string.Empty;
            Console.Error.WriteLine($"{summary.Status}: errors={diagnostics.ErrorCount}, warnings={diagnostics.WarningCount}, omitted={diagnostics.SuppressedIssueCount}{limit}");
            return summary.Status == SearchStatus.Cancelled ? Interrupted : SearchError;
        }
        catch (Exception exception) when (exception is ArgumentException or IOException)
        {
            Console.Error.WriteLine(exception.Message);
            return SearchError;
        }
        finally
        {
            Console.CancelKeyPress -= OnCancel;
        }
    }

    private static void WriteResult(FileResult result)
    {
        var row = new { path = result.FullPath, matches = result.Matches.Select(match => match.Location) };
        Console.Out.WriteLine(JsonSerializer.Serialize(row, JsonOptions));
    }

    // Report on the search worker so all rows have been written when the search exits.
    private sealed class InlineProgress<T>(Action<T> report) : IProgress<T>
    {
        public void Report(T value) => report(value);
    }
}
