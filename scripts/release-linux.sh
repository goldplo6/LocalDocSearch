#!/usr/bin/env bash
set -euo pipefail

if [[ $# -gt 1 ]]; then
    printf 'Usage: bash scripts/release-linux.sh [output-directory]\n' >&2
    exit 2
fi

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
output=${1:-"$root/artifacts/releases"}
name=LocalDocSearch-linux-x64
mkdir -p -- "$output"
output=$(cd -- "$output" && pwd)
candidate="$output/$name"
mkdir -- "$candidate"

# Keep RID-specific restore changes and build outputs outside the source tree.
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
snapshot="$work/source"
mkdir -p -- "$snapshot/src"
cp -- "$root/"{global.json,Directory.Build.props,Directory.Packages.props,NuGet.Config} "$snapshot/"
for project in LocalDocSearch.Cli LocalDocSearch.Core LocalDocSearch.Extractors; do
    mkdir -- "$snapshot/src/$project"
    cp -- "$root/src/$project/"{*.cs,*.csproj,packages.lock.json} "$snapshot/src/$project/"
done

export DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false
export NUGET_PACKAGES="${NUGET_PACKAGES:-$HOME/.nuget/packages}"
mkdir -p -- "$NUGET_PACKAGES"
NUGET_PACKAGES=$(cd -- "$NUGET_PACKAGES" && pwd)
dotnet_cmd=${DOTNET:-dotnet}
if [[ "$dotnet_cmd" == */* ]]; then
    dotnet_cmd=$(realpath -- "$dotnet_cmd")
fi
cd -- "$snapshot"
project=src/LocalDocSearch.Cli/LocalDocSearch.Cli.csproj
rid_args=(-r linux-x64 -p:SelfContained=true)
"$dotnet_cmd" restore "$project" --locked-mode
"$dotnet_cmd" restore "$project" "${rid_args[@]}" --force-evaluate
"$dotnet_cmd" restore "$project" "${rid_args[@]}" --locked-mode
package="$work/$name"
"$dotnet_cmd" publish "$project" "${rid_args[@]}" -c Release --no-restore -o "$package"

test -x "$package/docsearch"
"$package/docsearch" --help
cp -- "$root/"{LICENSE,README.md,THIRD-PARTY-NOTICES.md} "$package/"
mkdir -p -- "$package/docs" "$package/skills/docsearch"
cp -R -- "$root/docs/dependency-licenses" "$package/docs/"
cp -- "$root/skills/docsearch/SKILL.md" "$package/skills/docsearch/"
# The runtime version comes from the Linux runtime pack that supplied this binary.
for runtime in "$NUGET_PACKAGES"/microsoft.netcore.app.runtime.linux-x64/*; do
    if [[ -f "$runtime/runtimes/linux-x64/native/libcoreclr.so" ]] &&
        cmp -s "$package/libcoreclr.so" "$runtime/runtimes/linux-x64/native/libcoreclr.so"; then
        mkdir -- "$package/docs/dotnet-runtime"
        cp -- "$runtime/"{LICENSE.TXT,THIRD-PARTY-NOTICES.TXT} "$package/docs/dotnet-runtime/"
        break
    fi
done
test -f "$package/docs/dotnet-runtime/THIRD-PARTY-NOTICES.TXT"

tar -C "$work" -czf "$candidate/$name.tar.gz" "$name"
(cd -- "$candidate" && sha256sum -- "$name.tar.gz" > SHA256SUMS.txt)
printf 'Linux x64 package: %s/%s.tar.gz\n' "$candidate" "$name"
