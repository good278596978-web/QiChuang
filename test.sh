#!/bin/bash
set -eu
cd "$(dirname "$0")"
temp=$(mktemp -d)
mkdir "$temp/site"
if [ -n "${TEST_VIDEO:-}" ]; then cp "$TEST_VIDEO" "$temp/site/movie.mp4"; fi
sips -s format png Habitat.icns --resampleWidth 64 --out "$temp/icon.png" >/dev/null
cp "$temp/icon.png" "$temp/site/favicon.ico"
cp "$temp/icon.png" "$temp/site/icon.png"
echo '<title>(7) Local</title><nav><a href="/messages">私信<span id="dm"></span></a><a href="/activity">通知<span id="activity"></span></a></nav><img src="/icon.png" style="position:fixed;inset:0;width:100vw;height:100vh">' > "$temp/site/index.html"
mkdir -p "$temp/site/user/profile"
echo '<title>Profile</title>' > "$temp/site/user/profile/avatar.html"
swiftc -enable-bare-slash-regex -target arm64-apple-macos14.0 -module-cache-path /private/tmp/qichuang-cache Sources/MediaAuthor.swift Sources/Gallery.swift Sources/ImageSaving.swift Sources/VideoSaving.swift Sources/Messages.swift Sources/Browser.swift Sources/Store.swift Sources/Icons.swift Sources/Editor.swift Test.swift -o "$temp/QiChuangTests"
python3 -m http.server 18637 --bind 127.0.0.1 --directory "$temp/site" &
server=$!
trap 'kill "$server"' EXIT
sleep 1
kill -0 "$server"
"$temp/QiChuangTests"
