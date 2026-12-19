#!/bin/zsh
# 메뉴바 앱을 빌드한다. 사용법: zsh 메뉴바/만들기.sh
set -e
cd "${0:A:h}"
APP="AI 사용량.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp 아이콘.icns "$APP/Contents/Resources/AppIcon.icns"
swiftc -O -target arm64-apple-macos14.0 main.swift Usage.swift -o "$APP/Contents/MacOS/AIUsage"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.aiteam.usage</string>
<key>CFBundleName</key><string>AI 사용량</string>
<key>CFBundleExecutable</key><string>AIUsage</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSDesktopFolderUsageDescription</key><string>작업 폴더에 저장된 AI 사용량 기록을 읽습니다.</string>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
echo "완료: $PWD/$APP"
