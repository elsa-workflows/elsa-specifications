#!/usr/bin/env bash
# Pushes the packages of a release to the Elsa 4 Feedz feed as NuGet.org serves them.
#
# NuGet.org adds its repository signature to every package it accepts, so pushing the local build to both feeds
# publishes two different archives under one version. NuGet's own lock files ignore the signature, but Nuplane's lock
# hashes the whole archive. Taking the signed archive from NuGet.org gives both feeds the same bytes.
#
# Safe to run again: a version Feedz already holds is compared, never replaced.
#
# Usage: FEEDZ_API_KEY=<key> eng/mirror-to-feedz.sh <packages-dir>
set -euo pipefail

packages_dir="${1:?usage: $0 <packages-dir>}"
nuget_org=https://api.nuget.org/v3-flatcontainer
feedz=https://f.feedz.io/elsa-workflows/elsa-4/nuget
signed_dir=$(mktemp -d)
trap 'rm -rf "$signed_dir"' EXIT

# NuGet.org validates and signs a package before serving it, which usually takes minutes. A new version answers 404
# until then, on Feedz too for a moment after the push.
download() {
  curl --fail --silent --show-error --location --retry 60 --retry-delay 30 --retry-all-errors --output "$2" "$1"
}

for package in "$packages_dir"/*.nupkg; do
  nuspec=$(unzip -p "$package" '*.nuspec')
  id=$(sed -n 's:.*<id>\(.*\)</id>.*:\1:p' <<< "$nuspec" | tr '[:upper:]' '[:lower:]')
  version=$(sed -n 's:.*<version>\(.*\)</version>.*:\1:p' <<< "$nuspec" | tr '[:upper:]' '[:lower:]')
  path="$id/$version/$id.$version.nupkg"
  signed="$signed_dir/$id.$version.nupkg"

  download "$nuget_org/$path" "$signed"
  dotnet nuget push "$signed" --api-key "$FEEDZ_API_KEY" --source "$feedz/index.json" --skip-duplicate
  download "$feedz/v3/packages/$path" "$signed.feedz"
  if ! cmp "$signed" "$signed.feedz"; then
    echo "::error::$id $version on Feedz is not the archive NuGet.org serves. Release a new version; never replace this one." >&2
    exit 1
  fi
  echo "$id $version is identical on both feeds: sha256 $(sha256sum "$signed" | cut -d' ' -f1)"
done
