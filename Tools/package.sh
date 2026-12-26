#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
identity="${HUAYI_SIGN_IDENTITY:-$(git config --local --get huayi.signingIdentity 2>/dev/null || true)}"
identity="${identity:--}"
if [[ "$identity" == "-" ]]; then
    echo "本地临时签名 · 重新构建后系统可能要求重新授权划词。" >&2
fi
swift build -c release --product Huayi
bin=$(swift build -c release --show-bin-path)
stage=$(mktemp -d "$PWD/.build/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/划译.app"
contents="$bundle/Contents"
mkdir -p "$contents"/{MacOS,Resources,Frameworks} "$stage/Huayi.iconset" dist
cp Resources/Info.plist "$contents/"
cp Resources/llama-LICENSE.txt "$contents/Resources/"
cp "$bin/Huayi" "$contents/MacOS/"
swift Tools/Icon.swift "$stage/Huayi.iconset"
iconutil -c icns "$stage/Huayi.iconset" -o "$contents/Resources/Huayi.icns"
framework="$contents/Frameworks/llama.framework"
cp -R "$bin/llama.framework" "$framework"
lipo "$bin/llama.framework/llama" -thin "$(uname -m)" -output "$framework/Versions/A/llama"
rm -rf "$framework"/{Headers,Modules,Versions/A/Headers,Versions/A/Modules}
install_name_tool -add_rpath @executable_path/../Frameworks "$contents/MacOS/Huayi"
codesign --force --timestamp=none --sign "$identity" "$framework"
codesign --force --timestamp=none --sign "$identity" "$bundle"
codesign --verify --strict --deep "$bundle"
if [[ -e dist/划译.app ]]; then
    [[ "$(plutil -extract CFBundleIdentifier raw dist/划译.app/Contents/Info.plist)" == io.github.ninja0404.huayi ]]
    mv dist/划译.app "$stage/previous.app"
fi
mv "$bundle" dist/
du -sh dist/划译.app
