import { AppController } from '../app/AppController'
import { BlockedView } from './views/BlockedView'
import { CheckInView } from './views/CheckInView'
import {
  PAGE_BLOCKED,
  PAGE_CHECKIN,
  PAGE_GATE,
  PAGE_RULE,
  PageParam,
  openTarget,
} from './views/Common'
import { GateView } from './views/GateView'
import { RuleEditor } from './views/RuleEditor'
import { RulesTab } from './views/RulesTab'
import { SettingsTab } from './views/SettingsTab'
import { StatsTab } from './views/StatsTab'

/**
 * 主界面:Navigation 承载 规则 / 统计 / 设置 三个标签页,
 * 规则编辑、守门、冷静期拦截与目标询问作为导航页压在上面。
 * 前台每秒结算到期的规则并通知各页刷新;系统拦截页 / 通知拉起时按 AppController 给出的路由自动打开对应页面。
 */
@Entry
@Component
struct Index {
  @State currentTab: number = 0
  // 键与 AppController 的 STORAGE_ROUTE_SEQ 一致,有新的待处理路由时触发
  @StorageProp('fgRouteSeq') @Watch('onRoute') routeSeq: number = 0
  pathStack: NavPathStack = new NavPathStack()
  private timerId: number = -1

  aboutToAppear(): void {
    this.timerId = setInterval(() => {
      this.tick()
    }, 1000)
    // 冷启动时路由可能在页面创建前就已产生
    this.onRoute()
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) clearInterval(this.timerId)
  }

  private async tick(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.settleDue()
    controller.touch()
  }

  onRoute(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const pending = controller.takeRoute()
    if (pending === undefined) return
    this.pathStack.clear(false)
    openTarget(this.pathStack, pending.target, pending.fromSystem, false)
  }

  build() {
    Navigation(this.pathStack) {
      Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
        TabContent() {
          RulesTab({ pathStack: this.pathStack })
        }
        .tabBar($r('app.string.tab_rules'))

        TabContent() {
          StatsTab()
        }
        .tabBar($r('app.string.tab_stats'))

        TabContent() {
          SettingsTab()
        }
        .tabBar($r('app.string.tab_settings'))
      }
      .onChange((index: number) => {
        this.currentTab = index
      })
      .barHeight(56)
    }
    .hideTitleBar(true)
    .mode(NavigationMode.Stack)
    .navDestination(this.pageMap)
  }

  @Builder
  pageMap(name: string, param: Object) {
    if (name === PAGE_RULE) {
      RuleEditor({ ruleId: (param as PageParam).ruleId, pathStack: this.pathStack })
    } else if (name === PAGE_GATE) {
      GateView({ ruleId: (param as PageParam).ruleId, fromSystem: (param as PageParam).fromSystem, pathStack: this.pathStack })
    } else if (name === PAGE_BLOCKED) {
      BlockedView({ ruleId: (param as PageParam).ruleId, fromSystem: (param as PageParam).fromSystem, pathStack: this.pathStack })
    } else if (name === PAGE_CHECKIN) {
      CheckInView({ ruleId: (param as PageParam).ruleId, fromSystem: (param as PageParam).fromSystem, pathStack: this.pathStack })
    }
  }
}
