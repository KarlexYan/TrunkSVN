#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="TrunkSVN"
BUNDLE_ID="io.github.trunksvn"
VERSION="0.1.1-alpha"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
ICONSET="$DIST/AppIcon.iconset"
SIGN_ID="${SIGN_IDENTITY:--}"

cd "$ROOT"

echo "==> 1. 生成应用图标..."
rm -rf "$ICONSET"
mkdir -p "$ICONSET"

swift - "$ICONSET" <<'SWIFT'
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]
let sizes: [(Int, String)] = [
    (16, "icon_16x16.png"),
    (32, "icon_16x16@2x.png"),
    (32, "icon_32x32.png"),
    (64, "icon_32x32@2x.png"),
    (128, "icon_128x128.png"),
    (256, "icon_128x128@2x.png"),
    (256, "icon_256x256.png"),
    (512, "icon_256x256@2x.png"),
    (512, "icon_512x512.png"),
    (1024, "icon_512x512@2x.png"),
]

func renderIcon(px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // 圆角矩形背景（macOS Big Sur+ 图标比例）
    let margin = s * 0.08
    let rect = CGRect(x: margin, y: margin, width: s - margin * 2, height: s - margin * 2)
    let radius = rect.width * 0.225
    let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.clip()

    // 渐变：清爽的蓝绿渐变（致敬 TortoiseSVN 的绿 + macOS 的蓝）
    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.10, green: 0.62, blue: 0.56, alpha: 1.0),
        CGColor(red: 0.07, green: 0.36, blue: 0.58, alpha: 1.0),
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])

    // 顶部柔和光泽
    let gloss = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.22),
        CGColor(red: 1, green: 1, blue: 1, alpha: 0.0),
    ] as CFArray, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(gloss, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.midY), options: [])
    ctx.restoreGState()

    // 细边框
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.addPath(path)
    ctx.strokePath()

    // 绘分支树图形
    let lw = max(1.5, s * 0.055)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.98))
    ctx.setLineWidth(lw)
    ctx.setLineCap(.round)

    let xMain = s * 0.36
    let xBranch = s * 0.64
    let yBottom = s * 0.36
    let yMid = s * 0.53
    let yTop = s * 0.72

    // 主干线
    ctx.move(to: CGPoint(x: xMain, y: yBottom))
    ctx.addLine(to: CGPoint(x: xMain, y: yTop))
    ctx.strokePath()

    // 分支曲线
    ctx.move(to: CGPoint(x: xMain, y: yBottom + s * 0.04))
    ctx.addCurve(
        to: CGPoint(x: xBranch, y: yMid + s * 0.09),
        control1: CGPoint(x: xMain, y: yMid),
        control2: CGPoint(x: xBranch, y: yMid - s * 0.05))
    ctx.strokePath()

    // 节点圆点
    let r = max(2, s * 0.068)
    let nodes = [
        CGPoint(x: xMain, y: yBottom),
        CGPoint(x: xMain, y: yTop),
        CGPoint(x: xBranch, y: yMid + s * 0.11),
    ]
    for pt in nodes {
        ctx.fillEllipse(in: CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2))
    }

    // 底部 "SVN" 字样（大尺寸清晰显示）
    if px >= 64 {
        let font = NSFont.systemFont(ofSize: s * 0.155, weight: .heavy)
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white.withAlphaComponent(0.92),
            .kern: s * 0.015,
        ]
        let str = NSAttributedString(string: "SVN", attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: (s - sz.width) / 2, y: s * 0.145))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (px, name) in sizes {
    let data = renderIcon(px: px)
    try data.write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
SWIFT

iconutil -c icns "$ICONSET" -o "$DIST/AppIcon.icns"
rm -rf "$ICONSET"

echo "==> 2. 编译 Release 版本..."
# CommandLineTools 27.2 未自带 SwiftUIMacros 插件；若本机无完整 Xcode 则自动回退到 MacOSX26.x SDK
SDK_ARGS=()
if [ -z "${SDKROOT:-}" ] && [ ! -d "/Applications/Xcode.app" ]; then
    for cand in /Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk /Library/Developer/CommandLineTools/SDKs/MacOSX15*.sdk; do
        if [ -d "$cand" ]; then
            export SDKROOT="$cand"
            echo "   使用 SDK: $SDKROOT"
            break
        fi
    done
fi
swift build -c release --product "$APP_NAME"
BIN="$ROOT/.build/release/$APP_NAME"

echo "==> 3. 组装 $APP ..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
cp "$DIST/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -f "$DIST/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>zh_CN</string>
        <string>zh_TW</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.developer-tools</string>
</dict>
</plist>
EOF

echo "==> 4. 本地签名 ($SIGN_ID)..."
codesign --force --deep --sign "$SIGN_ID" "$APP"

echo "✅ 打包完成：$APP"
du -sh "$APP"
