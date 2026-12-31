#!/bin/zsh
# Build a self-contained native app for this Mac. No Xcode project needed.
set -eu
cd "$(dirname "$0")/.."
if [[ "$(uname -m)" != arm64 ]]; then
  echo "NewTerm requires an Apple silicon Mac and a native arm64 shell." >&2
  exit 1
fi
mkdir -p .build dist
stage=$(mktemp -d "$PWD/.build/package.XXXXXX")
trap 'rm -rf "$stage"' EXIT
project="$PWD"
if [[ "$#" == 1 && "$1" == --offline ]]; then
  dependency=Dependencies/SwiftTerm
  if [[ ! -f "$dependency/swifterm-terminfo" ]]; then
    echo "Use the full source release with Dependencies/ for an offline build." >&2
    exit 1
  fi
  project="$stage/Offline"
  mkdir -p "$project/Sources"
  cp Scripts/OfflinePackage.swift "$project/Package.swift"
  cp -R Sources/NewTerm "$dependency"/Sources/{SwiftTerm,SwiftTermBuildInfoGenerator} "$project/Sources/"
  cp -R "$dependency"/{Plugins,swifterm-terminfo} "$project/"
elif [[ "$#" != 0 ]]; then
  echo "Usage: ./Scripts/package.sh [--offline]" >&2
  exit 1
fi
swift build --package-path "$project" -c release --force-resolved-versions -Xswiftc -gnone
bin=$(swift build --package-path "$project" -c release --show-bin-path)
app="$stage/NewTerm.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res/Licenses"
exe="$app/Contents/MacOS/NewTerm"
cp -X "$bin/NewTerm" "$exe"
[[ "$(lipo -archs "$exe")" == arm64 ]] || { echo "Expected an arm64 binary." >&2; exit 1; }
strip -S "$exe"
if grep -aq 'App smoke checks complete' "$app/Contents/MacOS/NewTerm"; then
  echo "Refusing to package a smoke test executable." >&2
  exit 1
fi
cp -X Resources/Info.plist "$app/Contents/"
cp -X Resources/NewTerm.icns Resources/Integration.zsh "$res/"
mkdir "$res/Fonts"
cp -X Resources/Fonts/*.ttf Resources/Fonts/*-OFL.txt "$res/Fonts/"
cp -X LICENSE Licenses/*.txt "$res/Licenses/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"
if [[ -d dist/NewTerm.app ]]; then
  mv dist/NewTerm.app "$stage/previous.app"
fi
mv "$app" dist/NewTerm.app
echo "Built $PWD/dist/NewTerm.app"
