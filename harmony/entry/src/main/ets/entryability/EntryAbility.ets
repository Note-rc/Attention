import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { window } from '@kit.ArkUI'
import { AppController } from '../app/AppController'

const DOMAIN: number = 0x0001
const TAG: string = 'FocusGate'

export default class EntryAbility extends UIAbility {
  private ready: Promise<AppController> | undefined = undefined

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.ready = AppController.init(this.context.filesDir)
    this.handleWant(want)
  }

  /**
   * 应用已在运行时,系统拦截页再次拉起本应用走这里(singleton 启动模式)
   */
  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleWant(want)
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        hilog.error(DOMAIN, TAG, 'load content failed: %{public}s', JSON.stringify(err))
      }
    })
  }

  private handleWant(want: Want): void {
    const ready = this.ready
    if (ready === undefined) return
    ready
      .then((controller: AppController) => controller.handleWant(want))
      .catch((err: Error) => {
        hilog.error(DOMAIN, TAG, 'handle want failed: %{public}s', JSON.stringify(err))
      })
  }
}
