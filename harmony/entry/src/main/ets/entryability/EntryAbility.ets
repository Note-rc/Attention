import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { Logger, logE, logI } from '@focusgate/core'
import { AppController } from '../app/AppController'
import { AppLog, exitReasonText } from '../log/AppLog'

const LOG_TAG: string = 'ability'

export default class EntryAbility extends UIAbility {
  private ready: Promise<AppController> | undefined = undefined
  private log: Logger = AppLog.get()

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.log = AppLog.open(this.context.filesDir, 'main')
    // lastExit 是上一个进程的退出原因:JS_ERROR / CPP_CRASH / APP_FREEZE 说明上次是崩溃或卡死,NORMAL 才是正常退出
    logI(this.log, LOG_TAG, `onCreate launchReason=${launchParam.launchReason} lastExit=${exitReasonText(launchParam.lastExitReason)}`
      + ` bundle=${want.bundleName ?? '-'} ability=${want.abilityName ?? '-'}`)
    this.ready = AppController.init(this.context.filesDir, this.log)
    this.handleWant(want)
  }

  /**
   * 应用已在运行时,系统拦截页再次拉起本应用走这里(singleton 启动模式)
   */
  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    logI(this.log, LOG_TAG, `onNewWant bundle=${want.bundleName ?? '-'} ability=${want.abilityName ?? '-'}`)
    this.handleWant(want)
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        logE(this.log, LOG_TAG, `加载首页失败 code=${err.code}`)
      }
    })
  }

  onForeground(): void {
    logI(this.log, LOG_TAG, 'onForeground')
  }

  onBackground(): void {
    logI(this.log, LOG_TAG, 'onBackground')
  }

  onDestroy(): void {
    logI(this.log, LOG_TAG, 'onDestroy')
  }

  private handleWant(want: Want): void {
    const ready = this.ready
    if (ready === undefined) return
    ready
      .then((controller: AppController) => controller.handleWant(want))
      .catch((err: Error) => {
        logE(this.log, LOG_TAG, `处理 want 失败: ${err.message}`)
      })
  }
}
