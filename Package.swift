// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "MiscKit",
    defaultLocalization: "en",
    // 最低系统跟 Resources/Info.plist 的 LSMinimumSystemVersion 保持一致（14.0）。
    // 26 才有的 Liquid Glass 在视图层用 `if #available` 分支，14/15 回退成材质。
    platforms: [.macOS(.v14)],
    dependencies: [
        // 自动更新框架。Sparkle 2 对无 Apple 证书分发是官方支持的：
        // 更新包经 EdDSA 通道校验即可安装（SUUpdateValidator: "adhoc signing can be used at minimum"），
        // 所以 CI 出包可以全程 ad-hoc，不需要把任何 Apple 证书搬上 GitHub Actions。
        .package(url: "https://github.com/sparkle-project/Sparkle", from: "2.10.1"),
    ],
    targets: [
        // Argon2id 参考实现（CC0 / Apache-2.0），只编 ref 版本、不启 pthread。
        // 备份的 KDF 走这个 C target；Swift 侧不自己实现密码学。
        .target(
            name: "CArgon2",
            path: "Sources/CArgon2",
            sources: [
                "src/argon2.c",
                "src/core.c",
                "src/encoding.c",
                "src/ref.c",
                "src/thread.c",
                "src/blake2/blake2b.c",
            ],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("include"),
                .define("ARGON2_NO_THREADS"),
            ]
        ),
        .target(
            name: "MiscKitCore",
            dependencies: ["CArgon2"],
            path: "Sources/MiscKitCore",
            resources: [.process("Resources")],
            swiftSettings: [.enableUpcomingFeature("InternalImportsByExports")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "MiscKit",
            dependencies: ["MiscKitCore", "Sparkle"],
            path: "Sources/MiscKit",
            // Sparkle.framework 进 .app 时放 Contents/Frameworks/（由 make-app.sh 拷贝），
            // 主二进制默认只有 @loader_path（MacOS/），补上这条才能在组装好的 .app 里找到 framework。
            // unsafeFlags 会限制本包不能被下游依赖——终态应用无妨。
            linkerSettings: [
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@loader_path/../Frameworks"]),
            ]
        ),
        .testTarget(
            name: "MiscKitCoreTests",
            dependencies: ["MiscKitCore"],
            path: "Tests/MiscKitCoreTests",
            exclude: ["Fixtures"]
        ),
    ]
)
