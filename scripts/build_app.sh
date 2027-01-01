#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="TrunkSVN"
BUNDLE_ID="io.github.trunksvn"
VERSION="1.0.0-rc.1"
DIST="$ROOT/dist"
APP="$DIST/$APP_NAME.app"
ICONSET="$DIST/AppIcon.iconset"
LOCAL_CERT_NAME="TrunkSVN Local Sign"
if [ -n "${SIGN_IDENTITY:-}" ]; then
    SIGN_ID="$SIGN_IDENTITY"
else
    # 若本机钥匙串已配置 "TrunkSVN Local Sign" 固定代码签名证书，自动优先沿用，避免每次编译都弹出钥匙串授权框
    LOCAL_HASH="$(security find-identity -v -p codesigning 2>/dev/null | awk -v name="\"$LOCAL_CERT_NAME\"" '$0 ~ name { print $2; exit }')"
    SIGN_ID="${LOCAL_HASH:--}"
fi

cd "$ROOT"

# 若本机刚装好 Xcode 尚未同意许可协议，回退到已授权的 CommandLineTools 编译
if ! swift --version >/dev/null 2>&1; then
    if [ -d "/Library/Developer/CommandLineTools" ]; then
        export DEVELOPER_DIR="/Library/Developer/CommandLineTools"
        echo "   检测到 Xcode 尚未完成首次许可确认，临时使用 CommandLineTools 编译（稍后可运行 sudo xcodebuild -license）"
    fi
fi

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

func squirclePath(in rect: CGRect, radius: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let x0 = rect.minX, y0 = rect.minY, x1 = rect.maxX, y1 = rect.maxY
    let r = radius, k: CGFloat = r * 1.28
    p.move(to: CGPoint(x: x0 + k, y: y1))
    p.addLine(to: CGPoint(x: x1 - k, y: y1))
    p.addCurve(to: CGPoint(x: x1, y: y1 - k), control1: CGPoint(x: x1 - r * 0.25, y: y1), control2: CGPoint(x: x1, y: y1 - r * 0.25))
    p.addLine(to: CGPoint(x: x1, y: y0 + k))
    p.addCurve(to: CGPoint(x: x1 - k, y: y0), control1: CGPoint(x: x1, y: y0 + r * 0.25), control2: CGPoint(x: x1 - r * 0.25, y: y0))
    p.addLine(to: CGPoint(x: x0 + k, y: y0))
    p.addCurve(to: CGPoint(x: x0, y: y0 + k), control1: CGPoint(x: x0 + r * 0.25, y: y0), control2: CGPoint(x: x0, y: y0 + r * 0.25))
    p.addLine(to: CGPoint(x: x0, y: y1 - k))
    p.addCurve(to: CGPoint(x: x0 + k, y: y1), control1: CGPoint(x: x0, y: y1 - r * 0.25), control2: CGPoint(x: x0 + r * 0.25, y: y1))
    p.closeSubpath()
    return p
}

func makeBitmap(_ px: Int, draw: (CGContext, CGFloat) -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    draw(ctx, CGFloat(px))
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

/// 方案 C2-C：Apple 极简白底 + 严格左右镜像三环 Y 树干 + 蓝→青绿丝滑渐变
func renderIcon(px: Int) -> Data {
    let rep = makeBitmap(px) { ctx, s in
        let m = s * 0.095
        let rect = CGRect(x: m, y: m, width: s - m * 2, height: s - m * 2)
        let sqPath = squirclePath(in: rect, radius: rect.width * 0.225)
        let cs = CGColorSpaceCreateDeviceRGB()

        // 柔和 macOS 底部投影
        if px >= 32 {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.032, color: CGColor(gray: 0, alpha: 0.20))
            ctx.addPath(sqPath)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fillPath()
            ctx.restoreGState()
        }

        // 纯白微灰苹果基底渐变
        ctx.saveGState()
        ctx.addPath(sqPath)
        ctx.clip()
        let bg = CGGradient(colorsSpace: cs, colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
            CGColor(red: 0.968, green: 0.974, blue: 0.984, alpha: 1.0),
            CGColor(red: 0.928, green: 0.938, blue: 0.955, alpha: 1.0),
        ] as CFArray, locations: [0.0, 0.55, 1.0])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: rect.midX, y: rect.maxY), end: CGPoint(x: rect.midX, y: rect.minY), options: [])
        ctx.restoreGState()

        // 极细外轮廓描边
        ctx.addPath(sqPath)
        ctx.setStrokeColor(CGColor(gray: 0, alpha: 0.07))
        ctx.setLineWidth(max(0.75, s * 0.004))
        ctx.strokePath()

        // 严格左右镜像 Y 骨架参数
        let xMid = s * 0.50
        let dx = s * 0.155
        let xL = xMid - dx, xR = xMid + dx
        let yBot = s * 0.275, yFork = s * 0.435, yTop = s * 0.715
        let stroke = max(1.6, s * 0.056)
        let outerR = s * 0.080
        let innerR = px <= 16 ? s * 0.024 : s * 0.034

        // 离屏构建完整 Y 蒙版，避免任何接缝
        let maskRep = makeBitmap(px) { mctx, ms in
            mctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            mctx.setFillColor(CGColor(gray: 0, alpha: 1))
            mctx.setLineWidth(stroke)
            mctx.setLineCap(.round)
            mctx.setLineJoin(.round)

            mctx.move(to: CGPoint(x: xMid, y: yBot))
            mctx.addLine(to: CGPoint(x: xMid, y: yFork))
            mctx.move(to: CGPoint(x: xMid, y: yFork))
            mctx.addCurve(to: CGPoint(x: xL, y: yTop),
                          control1: CGPoint(x: xMid, y: ms * 0.565),
                          control2: CGPoint(x: xL, y: ms * 0.575))
            mctx.move(to: CGPoint(x: xMid, y: yFork))
            mctx.addCurve(to: CGPoint(x: xR, y: yTop),
                          control1: CGPoint(x: xMid, y: ms * 0.565),
                          control2: CGPoint(x: xR, y: ms * 0.575))
            mctx.strokePath()

            let nodes = [CGPoint(x: xMid, y: yBot), CGPoint(x: xL, y: yTop), CGPoint(x: xR, y: yTop)]
            for pt in nodes {
                mctx.fillEllipse(in: CGRect(x: pt.x - outerR, y: pt.y - outerR, width: outerR * 2, height: outerR * 2))
            }
            mctx.setBlendMode(.clear)
            for pt in nodes {
                mctx.fillEllipse(in: CGRect(x: pt.x - innerR, y: pt.y - innerR, width: innerR * 2, height: innerR * 2))
            }
        }
        guard let mask = maskRep.cgImage else { return }

        // 无缝斜向蓝→青绿渐变着色
        ctx.saveGState()
        if px >= 32 {
            ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.011), blur: s * 0.024, color: CGColor(red: 0, green: 0.33, blue: 0.80, alpha: 0.15))
        }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.clip(to: CGRect(x: 0, y: 0, width: s, height: s), mask: mask)
        let grad = CGGradient(colorsSpace: cs, colors: [
            CGColor(red: 0.0, green: 0.42, blue: 0.96, alpha: 1),
            CGColor(red: 0.05, green: 0.57, blue: 0.98, alpha: 1),
            CGColor(red: 0.12, green: 0.78, blue: 0.62, alpha: 1),
        ] as CFArray, locations: [0.0, 0.46, 1.0])!
        ctx.drawLinearGradient(grad,
                               start: CGPoint(x: xL, y: yBot),
                               end: CGPoint(x: xR + outerR, y: yTop),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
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
# CommandLineTools 27.2 未自带 SwiftUIMacros 插件；若当前使用 CLT 则自动回退到 MacOSX26.x SDK
ACTIVE_DEV="${DEVELOPER_DIR:-$(xcode-select -p 2>/dev/null || true)}"
if [ -z "${SDKROOT:-}" ] && [[ "$ACTIVE_DEV" == *CommandLineTools* ]]; then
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

echo "==> 3. 编译 Finder Sync 扩展 (TrunkSVNFinderSync.appex)..."
EXT_NAME="TrunkSVNFinderSync"
EXT_ID="${BUNDLE_ID}.FinderSync"
EXT_APP="$APP/Contents/PlugIns/${EXT_NAME}.appex"
SDK_PATH="${SDKROOT:-$(xcrun --show-sdk-path)}"

echo "==> 4. 组装 $APP ..."
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$EXT_APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"
# SwiftPM 默认把 Mach-O sdk 写成 deployment target (14.0)，导致 macOS 26/27 退回旧版兼容窗口；
# 用 vtool 写回真实构建 SDK 版本，即可启用 macOS 26/27 原生悬浮 Liquid Glass 侧边栏与工具栏
SDK_VER="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || true)"
if [ -n "$SDK_VER" ]; then
    xcrun vtool -set-build-version macos 14.0 "$SDK_VER" -replace \
        -output "$APP/Contents/MacOS/$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"
fi
cp "$DIST/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
rm -f "$DIST/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

HOST_ARCH="$(uname -m)"
swiftc -O -parse-as-library -application-extension \
    -sdk "$SDK_PATH" \
    -target "${HOST_ARCH}-apple-macos14.0" \
    -module-name "$EXT_NAME" \
    -framework Cocoa \
    -framework FinderSync \
    -Xlinker -e -Xlinker _NSExtensionMain \
    "$ROOT/Sources/TrunkSVNFinderSync/FinderSync.swift" \
    -o "$EXT_APP/Contents/MacOS/$EXT_NAME"

cat > "$EXT_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>TrunkSVN Finder</string>
    <key>CFBundleExecutable</key>
    <string>$EXT_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$EXT_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$EXT_NAME</string>
    <key>CFBundlePackageType</key>
    <string>XPC!</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
    <key>NSExtension</key>
    <dict>
        <key>NSExtensionAttributes</key>
        <dict/>
        <key>NSExtensionPointIdentifier</key>
        <string>com.apple.FinderSync</string>
        <key>NSExtensionPrincipalClass</key>
        <string>${EXT_NAME}.FinderSync</string>
    </dict>
</dict>
</plist>
EOF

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
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>
            <string>$BUNDLE_ID</string>
            <key>CFBundleURLSchemes</key>
            <array>
                <string>trunksvn</string>
            </array>
        </dict>
    </array>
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

echo "==> 5. 由内向外签名 ($SIGN_ID)..."
SIGN_TS_FLAGS=()
if [ "$SIGN_ID" != "-" ]; then
    SIGN_TS_FLAGS=(--timestamp=none)
fi
codesign --force --sign "$SIGN_ID" "${SIGN_TS_FLAGS[@]}" \
    --entitlements "$ROOT/Sources/TrunkSVNFinderSync/TrunkSVNFinderSync.entitlements" \
    "$EXT_APP"
codesign --force --sign "$SIGN_ID" "${SIGN_TS_FLAGS[@]}" "$APP"
codesign --verify --deep --strict "$APP"

echo "✅ 打包完成：$APP"
du -sh "$APP"
