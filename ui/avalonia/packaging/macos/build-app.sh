#!/usr/bin/env bash
# Native AOT で発行した cc-ran-ui を cc-ran-ui.app にまとめ、ad-hoc 署名する（macOS 専用）。
#
# 使い方: build-app.sh <publish-dir> <out-dir> [version]
#   publish-dir  dotnet publish -r osx-arm64 -c Release の出力（cc-ran-ui と *.dylib がある所）
#   out-dir      cc-ran-ui.app を作る場所
#   version      Info.plist に書くバージョン（省略時 0.0.0）
set -euo pipefail

if [ "$#" -lt 2 ]; then
  echo "usage: $0 <publish-dir> <out-dir> [version]" >&2
  exit 2
fi

publish_dir="$1"
out_dir="$2"
version="${3:-0.0.0}"
here="$(cd "$(dirname "$0")" && pwd)"

if [ ! -x "$publish_dir/cc-ran-ui" ]; then
  echo "cc-ran-ui が見つかりません: $publish_dir" >&2
  exit 1
fi

if [ ! -f "$here/cc-ran-ui.icns" ]; then
  echo "アイコン（cc-ran-ui.icns）が見つかりません: $here（ui/avalonia で dotnet run --project tools/CcRan.IconGen）" >&2
  exit 1
fi

app="$out_dir/cc-ran-ui.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

cp "$here/Info.plist" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $version" "$app/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $version" "$app/Contents/Info.plist"

# Info.plist の CFBundleIconFile（cc-ran-ui）が指すアイコン。
cp "$here/cc-ran-ui.icns" "$app/Contents/Resources/"

# 実行ファイルと、それが読み込むネイティブライブラリだけを入れる（.dSYM などのデバッグ情報は入れない）。
cp "$publish_dir/cc-ran-ui" "$app/Contents/MacOS/"
found_dylib=0
for lib in "$publish_dir"/*.dylib; do
  [ -e "$lib" ] || continue
  cp "$lib" "$app/Contents/MacOS/"
  found_dylib=1
done
if [ "$found_dylib" -eq 0 ]; then
  echo "ネイティブライブラリ（*.dylib）が見つかりません: $publish_dir" >&2
  exit 1
fi

codesign --force --deep -s - "$app"
codesign --verify --deep --strict "$app"

echo "$app"
ls -l "$app/Contents/MacOS"
