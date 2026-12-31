// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "TrunkSVN",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "TrunkSVN", targets: ["TrunkSVN"]),
        .library(name: "SVNKit", targets: ["SVNKit"]),
    ],
    targets: [
        // 核心层：封装 svn 命令行、解析 XML 输出、行级 diff、钥匙串
        .target(name: "SVNKit"),
        // SwiftUI 图形界面
        .executableTarget(name: "TrunkSVN", dependencies: ["SVNKit"]),
        // 冒烟测试：用 svnadmin 建本地仓库，跑一遍核心命令
        .executableTarget(name: "SVNKitSmoke", dependencies: ["SVNKit"]),
    ]
)
