import Testing
import FocusCoreVectors

// 共享向量的执行逻辑在 FocusCoreVectors 里(不依赖测试框架,可用 `swift run FocusCoreVectorRunner` 直接跑)。
// 这里用 Swift Testing 包一层,供 Xcode 与完整工具链的 `swift test` 使用;
// 只装 Command Line Tools 时编译不了 Swift Testing,改用 `swift run FocusCoreVectorRunner`。

@Suite("FocusCore Shared Vectors")
struct VectorTests {
    private func assertClean(_ suite: VectorSuite) {
        #expect(suite.cases > 0, "没有执行任何用例")
        #expect(suite.failures.isEmpty, Comment(rawValue: suite.failures.joined(separator: "\n")))
    }

    @Test("fsm.json 全部状态机与唤醒向量")
    func fsmVectors() throws {
        let suite = VectorSuite()
        try suite.runFsmFile("fsm.json")
        assertClean(suite)
    }

    @Test("fsm-managed.json 托管平台 usageDue 向量")
    func fsmManagedVectors() throws {
        let suite = VectorSuite()
        try suite.runFsmFile("fsm-managed.json")
        assertClean(suite)
    }

    @Test("merge.json 全部合并向量(含设备本地目标保留)")
    func mergeVectors() throws {
        let suite = VectorSuite()
        try suite.runMergeFile("merge.json")
        assertClean(suite)
    }

    @Test("导出过滤仅本设备 token 与跨设备导入校验")
    func exportFilterAndImportValidation() {
        let suite = VectorSuite()
        suite.runExportAndImportChecks()
        assertClean(suite)
    }

    @Test("导入时丢弃旧版本的限定时长会话")
    func legacyImport() {
        let suite = VectorSuite()
        suite.runLegacyImportChecks()
        assertClean(suite)
    }
}
