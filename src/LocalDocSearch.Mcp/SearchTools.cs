using System.ComponentModel;
using System.Text.Json.Serialization;
using LocalDocSearch.Core;
using LocalDocSearch.Extractors;
using ModelContextProtocol.Server;

namespace LocalDocSearch.Mcp;

[McpServerToolType]
public sealed class SearchTools
{
    [McpServerTool(Name = "search_documents", Title = "Search local documents", ReadOnly = true, Destructive = false, OpenWorld = false, Idempotent = true, UseStructuredContent = true)]
    [Description("Recursively searches supported local documents with a Boolean keyword expression. Reads files without modifying them or returning matched text. Returns absolute paths and source locations.")]
    public static async Task<SearchResponse> SearchDocuments(
        [Description("Folder to search. The server only reads files under this folder.")] string root,
        [Description("Keyword expression using AND, OR, parentheses, and quoted phrases; for example: error AND (timeout OR retry). Search is case-insensitive.")] string query,
        CancellationToken cancellationToken)
    {
        if (string.IsNullOrWhiteSpace(root))
            throw new ArgumentException("Search root must be a non-empty directory path.", nameof(root));
        if (string.IsNullOrWhiteSpace(query))
            throw new ArgumentException("Search query must not be empty.", nameof(query));

        var fullRoot = Path.GetFullPath(root);
        if (!Directory.Exists(fullRoot))
            throw new DirectoryNotFoundException($"Search directory does not exist: {fullRoot}");

        var parsed = LogicalQueryParser.Parse(query);
        if (!parsed.Success)
            throw new ArgumentException(parsed.Error ?? "Invalid search expression.", nameof(query));

        var request = new SearchRequest(fullRoot, parsed.Terms, ContextCharacters: 0)
        {
            Expression = parsed.Expression
        };
        var results = new List<SearchResult>();
        var engine = new TextSearchEngine(DocumentExtractorCatalog.CreateDefault());
        var summary = await engine.SearchAsync(
            request,
            results: new InlineProgress<FileResult>(file => results.Add(new SearchResult(
                file.FullPath,
                file.Matches.Select(match => match.Location).ToArray()))),
            cancellationToken: cancellationToken);

        return new SearchResponse(
            summary.Status.ToString(),
            summary.Progress.ScannedFiles,
            summary.Progress.MatchedFiles,
            summary.Progress.Occurrences,
            summary.Progress.SkippedFiles,
            summary.Diagnostics.ErrorCount,
            summary.Diagnostics.WarningCount,
            summary.Diagnostics.SuppressedIssueCount,
            summary.Diagnostics.ElapsedMilliseconds,
            summary.Diagnostics.LimitReason,
            results);
    }

    public sealed record SearchResult(string Path, IReadOnlyList<SourceLocator> Matches);

    public sealed record SearchResponse(
        string Status,
        int ScannedFiles,
        int MatchedFiles,
        int Occurrences,
        int SkippedFiles,
        long ErrorCount,
        long WarningCount,
        long SuppressedIssueCount,
        double ElapsedMilliseconds,
        [property: JsonIgnore(Condition = JsonIgnoreCondition.Never)]
        string? LimitReason,
        IReadOnlyList<SearchResult> Results);

    private sealed class InlineProgress<T>(Action<T> report) : IProgress<T>
    {
        public void Report(T value) => report(value);
    }
}
