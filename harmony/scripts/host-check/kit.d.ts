// 宿主机类型检查用的系统 Kit 声明,按官方文档手写,只覆盖 entry 代码用到的部分。
// 它只能证明 entry 对 core 的引用与 Kit 用法在类型上自洽,不能代替 DevEco 的 ArkTS 编译。
declare function canIUse(syscap: string): boolean

declare module '@kit.AbilityKit' {
  export namespace common {
    class Context {
      filesDir: string
    }
    class UIAbilityContext extends Context {}
  }
  export interface Want {
    parameters?: Record<string, Object>
  }
  export namespace AbilityConstant {
    interface LaunchParam {}
  }
  export class UIAbility {
    context: common.UIAbilityContext
    onCreate(want: Want, p: AbilityConstant.LaunchParam): void
    onNewWant(want: Want, p: AbilityConstant.LaunchParam): void
    onWindowStageCreate(ws: unknown): void
  }
}

declare module '@kit.PerformanceAnalysisKit' {
  export namespace hilog {
    function info(domain: number, tag: string, fmt: string, ...args: unknown[]): void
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

declare module '@kit.BasicServicesKit' {
  export interface BusinessError extends Error {
    code: number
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
    }
    interface File {
      fd: number
    }
    function accessSync(path: string): boolean
    function readTextSync(path: string): string
    function openSync(path: string, mode: number): File
    function writeSync(fd: number, data: string): number
    function fsyncSync(fd: number): void
    function closeSync(file: File | number): void
    function renameSync(oldPath: string, newPath: string): void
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
  export namespace appPicker {
    function startAppPicker(context: common.Context, appSelection: guardService.AppInfo): Promise<string[]>
  }
}
