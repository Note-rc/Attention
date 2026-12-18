// 宿主机类型检查用的系统 Kit 声明,按官方文档手写,只覆盖 entry 代码用到的部分。
// 它只能证明 entry 对 core 的引用与 Kit 用法在类型上自洽,不能代替 DevEco 的 ArkTS 编译。
declare function canIUse(syscap: string): boolean
/** 资源引用,只覆盖用到的 id */
declare function $r(name: string): { id: number }
/** 资源引用,只覆盖用到的 id */
declare function $r(name: string): { id: number }
declare function setTimeout(handler: () => void, ms: number): number
/** ArkUI 全局的应用级存储,只覆盖控制器用到的部分 */
declare class AppStorage {
  static setOrCreate<T>(propName: string, newValue: T): boolean
}

declare module '@kit.AbilityKit' {
  export namespace common {
    class ResourceManager {
      getStringSync(resId: number): string
    }
    class Context {
      filesDir: string
      resourceManager: ResourceManager
    }
    class UIAbilityContext extends Context {}
  }
  export interface Want {
    bundleName?: string
    abilityName?: string
    parameters?: Record<string, Object>
  }
  export namespace wantAgent {
    enum OperationType {
      UNKNOWN_TYPE = 0,
      START_ABILITY = 1,
    }
    enum WantAgentFlags {
      ONE_TIME_FLAG = 0,
      UPDATE_PRESENT_FLAG = 2,
    }
    interface WantAgentInfo {
      wants: Want[]
      actionType?: OperationType
      requestCode: number
      actionFlags?: WantAgentFlags[]
    }
    type WantAgent = object
    function getWantAgent(info: WantAgentInfo): Promise<WantAgent>
  }
  export class ExtensionAbility {}
  export namespace AbilityConstant {
    // launchReason / lastExitReason 是枚举,这里只关心数值
    interface LaunchParam {
      launchReason: number
      lastExitReason: number
    }
  }
  export class UIAbility {
    context: common.UIAbilityContext
    onCreate(want: Want, p: AbilityConstant.LaunchParam): void
    onNewWant(want: Want, p: AbilityConstant.LaunchParam): void
    onWindowStageCreate(ws: unknown): void
    onForeground(): void
    onBackground(): void
    onDestroy(): void | Promise<void>
  }
}

declare module '@kit.PerformanceAnalysisKit' {
  export namespace hilog {
    function debug(domain: number, tag: string, fmt: string, ...args: unknown[]): void
    function info(domain: number, tag: string, fmt: string, ...args: unknown[]): void
    function warn(domain: number, tag: string, fmt: string, ...args: unknown[]): void
    function error(domain: number, tag: string, fmt: string, ...args: unknown[]): void
  }
}

declare module '@kit.ArkTS' {
  export namespace util {
    function generateRandomUUID(entropyCache?: boolean): string
  }
}

declare module '@kit.ArkUI' {
  export namespace window {
    interface WindowStage {
      loadContent(path: string, cb: (err: { code: number }) => void): void
    }
  }
}

declare module '@kit.NotificationKit' {
  import { wantAgent } from '@kit.AbilityKit'
  export namespace notificationManager {
    enum ContentType {
      NOTIFICATION_CONTENT_BASIC_TEXT = 1,
    }
    interface NotificationBasicContent {
      title: string
      text: string
    }
    interface NotificationContent {
      notificationContentType: ContentType
      normal?: NotificationBasicContent
    }
    interface NotificationRequest {
      id?: number
      content: NotificationContent
      wantAgent?: wantAgent.WantAgent
    }
    enum SlotType {
      SERVICE_INFORMATION = 2,
    }
    function publish(request: NotificationRequest): Promise<void>
    function cancel(id: number): Promise<void>
    function isNotificationEnabled(): Promise<boolean>
    function requestEnableNotification(context: unknown): Promise<void>
  }
}

declare module '@kit.BasicServicesKit' {
  export interface BusinessError extends Error {
    code: number
  }
  // 设备信息,只覆盖日志启动标记用到的字段
  export namespace deviceInfo {
    const productModel: string
    const osFullName: string
  }
}

declare module '@kit.CoreFileKit' {
  export namespace fileIo {
    enum OpenMode {
      READ_ONLY = 0,
      WRITE_ONLY = 1,
      READ_WRITE = 2,
      CREATE = 64,
      TRUNC = 512,
      APPEND = 1024,
    }
    interface File {
      fd: number
    }
    interface Stat {
      size: number
    }
    function statSync(file: string | number): Stat
    function accessSync(path: string): boolean
    function readTextSync(path: string): string
    function openSync(path: string, mode: number): File
    function writeSync(fd: number, data: string): number
    function fsyncSync(fd: number): void
    function closeSync(file: File | number): void
    function renameSync(oldPath: string, newPath: string): void
    function mkdirSync(path: string): void
    function listFileSync(path: string): string[]
    function unlinkSync(path: string): void
  }
  // 文档选择器:导出日志时让用户选保存位置
  export namespace picker {
    class DocumentSaveOptions {
      newFileNames?: string[]
    }
    class DocumentViewPicker {
      constructor(context: unknown)
      save(options?: DocumentSaveOptions): Promise<string[]>
    }
  }
}

// 签名摘自 developer.huawei.com 的 guardService / appPicker 参考页(基础能力 6.0.0(20),INCLUSIVE_DURATION_TYPE 6.0.2(22))
declare module '@kit.ScreenTimeGuardKit' {
  import { common } from '@kit.AbilityKit'
  export namespace guardService {
    enum AuthStatus {
      AUTH_INIT = -1,
      AUTH_GRANTED = 0,
      AUTH_DENIED = 1,
    }
    enum TimeStrategyType {
      START_END_TIME_TYPE = 1,
      TOTAL_DURATION_TYPE = 2,
      INCLUSIVE_DURATION_TYPE = 3,
    }
    enum RestrictionType {
      TRUSTLIST_TYPE = 1,
      BLOCKLIST_TYPE = 2,
    }
    interface AppInfo {
      appTokens: string[]
    }
    interface TimeStrategy {
      type: TimeStrategyType
      startTime?: string
      endTime?: string
      totalDuration?: number
      repeat?: number[]
    }
    interface GuardStrategy {
      name: string
      timeStrategy: TimeStrategy
      appInfo: AppInfo
      appRestrictionType: RestrictionType
    }
    function requestUserAuth(context: common.UIAbilityContext): Promise<void>
    function getUserAuthStatus(): Promise<AuthStatus>
    function addGuardStrategy(s: GuardStrategy): Promise<void>
    function updateGuardStrategy(name: string, s: GuardStrategy): Promise<void>
    function queryGuardStrategies(): Promise<GuardStrategy[]>
    function removeGuardStrategy(name: string): Promise<void>
    function startGuardStrategy(name: string): Promise<void>
    function stopGuardStrategy(name: string): Promise<void>
    function setAppsRestriction(info: AppInfo, t: RestrictionType): Promise<void>
    function releaseAppsRestriction(info: AppInfo, t: RestrictionType): Promise<void>
  }
  // 与 SDK 声明保持一致:这个类型上拿不到 Context 的成员(如 filesDir),需要转型
  export class TimeGuardExtensionContext {}
  export class TimeGuardExtensionAbility {
    context: TimeGuardExtensionContext
    onStart(strategyName: string): Promise<void>
    onStop(strategyName: string): Promise<void>
    onUserAuthSwitchOn(): Promise<void>
    onUserAuthSwitchOff(): Promise<void>
  }
  export namespace appPicker {
    function startAppPicker(context: common.Context, appSelection: guardService.AppInfo): Promise<string[]>
  }
}
