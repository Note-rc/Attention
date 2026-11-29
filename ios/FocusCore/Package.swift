// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FocusCore",
    platforms: [
        .iOS(.v16),
        .macOS(.v13),
    ],
    products: [
        .library(name: "FocusCore", targets: ["FocusCore"]),
    ],
    targets: [
        // 纯逻辑:FSM / 合并 / 校验,主 App 与三个扩展共用
        .target(name: "FocusCore"),
        // 共享向量执行器:不依赖测试框架,不作为产品对外暴露
        .target(name: "FocusCoreVectors", dependencies: ["FocusCore"]),
        // `swift run FocusCoreVectorRunner`:只需 Swift 工具链(Command Line Tools 即可)
        .executableTarget(name: "FocusCoreVectorRunner", dependencies: ["FocusCoreVectors"]),
        // Swift Testing 包装,需 Xcode 或完整 Swift 工具链
        .testTarget(name: "FocusCoreTests", dependencies: ["FocusCoreVectors"]),
    ]
)
