import Foundation

// 常量,与 docs/spec/data-model.md 保持一致。

public enum FocusConstants {
    public static let schemaVersion = 1
    public static let minuteMs: Int64 = 60_000
    public static let dayMs: Int64 = 86_400_000

    public static let goalMinLength = 2
    public static let checkInOptionsMin = [5, 10, 15]
    public static let checkInRepromptMs: Int64 = 120_000
    public static let escalateMinIntervalMin = 1
    public static let forceEndNotDoneCount = 10

    /// 创建带默认值的新规则
    /// id: 规则 ID
    /// deviceId: 当前设备标识
    /// now: 当前时间戳(毫秒)
    /// name: 规则名称
    public static func createDefaultRule(
        id: String,
        deviceId: String,
        now: Int64,
        name: String = "新规则"
    ) -> GuardRule {
        GuardRule(
            id: id,
            name: name,
            targets: [],
            enabled: true,
            checkInIntervalMin: 15,
            graceLeaveSec: 600,
            maxNotDoneCount: 3,
            deviceId: deviceId,
            schemaVersion: schemaVersion,
            updatedAt: now,
            deleted: false
        )
    }

    /// 创建带默认值的全局设置
    /// deviceId: 当前设备标识
    /// now: 当前时间戳(毫秒)
    public static func createDefaultSettings(deviceId: String, now: Int64) -> Settings {
        Settings(
            notificationsEnabled: true,
            deviceId: deviceId,
            schemaVersion: schemaVersion,
            updatedAt: now,
            deleted: false
        )
    }
}
