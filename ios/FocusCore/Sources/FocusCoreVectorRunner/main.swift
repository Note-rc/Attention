import Foundation
import FocusCoreVectors

// 用法:swift run FocusCoreVectorRunner [向量目录]
// 不依赖 XCTest / Swift Testing,只要有 Swift 工具链即可跑通共享向量;有失败时以非 0 退出。

let args = CommandLine.arguments.dropFirst()
let dir = args.first.map { URL(fileURLWithPath: $0) } ?? VectorSuite.defaultVectorsDir

let files: [(label: String, run: (VectorSuite) throws -> Void)] = [
    ("fsm.json", { try $0.runFsmFile("fsm.json") }),
    ("fsm-managed.json", { try $0.runFsmFile("fsm-managed.json") }),
    ("merge.json", { try $0.runMergeFile("merge.json") }),
    ("export/import", { $0.runExportAndImportChecks() }),
    ("legacy import", { $0.runLegacyImportChecks() }),
]

var failed = false
for (label, run) in files {
    let suite = VectorSuite(vectorsDir: dir)
    do {
        try run(suite)
    } catch {
        print("ERROR \(label): \(error)")
        failed = true
        continue
    }
    if suite.cases == 0 {
        print("FAIL  \(label): 没有执行任何用例(目录 \(dir.path) 是否正确?)")
        failed = true
    } else if suite.failures.isEmpty {
        print("PASS  \(label): \(suite.cases) 个用例, \(suite.checks) 次比较")
    } else {
        print("FAIL  \(label): \(suite.failures.count) 处不匹配")
        suite.failures.prefix(20).forEach { print("      \($0)") }
        failed = true
    }
}
exit(failed ? 1 : 0)
