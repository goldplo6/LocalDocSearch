#requires -Version 7.0
param(
    [Parameter(Mandatory)][ValidateSet('win-x64','linux-x64')][string]$Rid,
    [Parameter(Mandatory)][ValidatePattern('^\d+\.\d+\.\d+-rc\.\d+$')][string]$Version,
    [Parameter(Mandatory)][string]$OutputRoot
)

$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
$root = Split-Path $PSScriptRoot -Parent
$output = [IO.Path]::GetFullPath($OutputRoot)
$name = "LocalDocSearch-MCP-$Version-$Rid"
$work = New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) ('docsearch-mcp-' + [guid]::NewGuid().ToString('N')))
$source = Join-Path $work.FullName 'source'
$package = Join-Path $work.FullName $name
$cache = Join-Path $work.FullName 'packages'
$previousCache = $env:NUGET_PACKAGES

function Copy-PinnedNotice($Repository, $Commit, $File, $Hash) {
    $destination = Join-Path $notices ($Repository.Replace('/', '-') + '-' + $File)
    Invoke-WebRequest "https://raw.githubusercontent.com/$Repository/$Commit/$File" -OutFile $destination
    if ((Get-FileHash $destination).Hash -cne $Hash) { throw "License hash mismatch for $Repository/$File" }
}

try {
    New-Item -ItemType Directory (Join-Path $source 'src'), $output -Force | Out-Null
    foreach ($file in 'global.json','Directory.Build.props','Directory.Packages.props','NuGet.Config') {
        Copy-Item (Join-Path $root $file) $source
    }
    foreach ($project in 'LocalDocSearch.Core','LocalDocSearch.Extractors','LocalDocSearch.Mcp') {
        $destination = New-Item -ItemType Directory (Join-Path $source "src/$project")
        Get-ChildItem (Join-Path $root "src/$project") -File | Where-Object {
            $_.Extension -in '.cs','.csproj' -or $_.Name -eq 'packages.lock.json'
        } | Copy-Item -Destination $destination.FullName
    }
    $env:NUGET_PACKAGES = $cache
    Push-Location $source
    try {
        $projectFile = 'src/LocalDocSearch.Mcp/LocalDocSearch.Mcp.csproj'
        dotnet restore $projectFile --locked-mode
        dotnet restore $projectFile -r $Rid -p:SelfContained=true --force-evaluate
        dotnet restore $projectFile -r $Rid -p:SelfContained=true --locked-mode
        dotnet publish $projectFile -c Release -r $Rid --self-contained true --no-restore -o $package `
            "-p:Version=$Version" '-p:DebugType=none' '-p:DebugSymbols=false'
    } finally { Pop-Location }

    foreach ($file in 'README.md','LICENSE','THIRD-PARTY-NOTICES.md') {
        Copy-Item (Join-Path $root $file) $package
    }
    $notices = (New-Item -ItemType Directory (Join-Path $package 'docs/mcp-dependency-licenses') -Force).FullName
    Copy-Item (Join-Path $root 'docs/dependency-licenses') (Join-Path $package 'docs') -Recurse
    Copy-Item (Join-Path $root 'docs/dependency-licenses.sources.json') (Join-Path $package 'docs')
    foreach ($dependency in Get-ChildItem $cache -Directory) {
        foreach ($release in Get-ChildItem $dependency.FullName -Directory) {
            $files = @(Get-ChildItem $release.FullName -File | Where-Object Name -Match '^(licen[cs]e|notice|third.?party|copying)')
            if ($files.Count -eq 0) { continue }
            $destination = New-Item -ItemType Directory (Join-Path $notices "$($dependency.Name)/$($release.Name)") -Force
            $files | Copy-Item -Destination $destination.FullName
        }
    }
    Copy-PinnedNotice modelcontextprotocol/csharp-sdk 4cbf42ef107763f0bc75c358af8cb2dfe47a769a LICENSE 7C6A686D2B34B86AD8C726E0AC4D76903B525F251D73E617F8DB3879FA8F11FC
    Copy-PinnedNotice dotnet/extensions 25f07afa51034e37b334210642d7dc5f191c142d LICENSE 47F0AD8BA753EAE5DE6178291CD8F38BBB42D2368B177F8E11714AD17C701275
    Copy-PinnedNotice dotnet/extensions 25f07afa51034e37b334210642d7dc5f191c142d THIRD-PARTY-NOTICES.TXT 07F3E74329ED32AC9229A75AE994B98B30AADB1D9947EEE926EED3D3FC4CF0C6

    $executable = if ($Rid -eq 'win-x64') { 'localdocsearch-mcp.exe' } else { 'localdocsearch-mcp' }
    $python = (Get-Command python -ErrorAction SilentlyContinue) ?? (Get-Command python3)
    & $python.Source (Join-Path $PSScriptRoot 'smoke-mcp.py') (Join-Path $package $executable)
    if ($Rid -eq 'win-x64') {
        Compress-Archive -LiteralPath $package -DestinationPath (Join-Path $output "$name.zip")
    } else {
        tar -C $work.FullName -czf (Join-Path $output "$name.tar.gz") $name
    }
} finally {
    $env:NUGET_PACKAGES = $previousCache
    Remove-Item -LiteralPath $work.FullName -Recurse -Force
}
