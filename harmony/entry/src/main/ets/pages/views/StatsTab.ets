import { LengthMetrics } from '@kit.ArkUI'
import {
  DayBucket,
  GuardRule,
  RuleTotals,
  RuleRuntime,
  Session,
  Totals,
  dailyBuckets,
  perRuleTotals,
  totalsOf,
  usedMs,
  withinDays,
} from '@focusgate/core'
import { AppController } from '../../app/AppController'
import { COLOR_CARD, COLOR_MUTED, COLOR_PRIMARY, Chip, dateTimeText, durationRes, modeRes, sessionStatusRes } from './Common'

const RANGE_DAYS: number[] = [1, 7, 30]
const RECENT_MAX: number = 20
const BAR_MAX_HEIGHT: number = 96

/**
 * 柱状图的一根柱子
 * key: 日期 YYYY-MM-DD
 * label: 横轴文字,不显示为空串
 * minutes: 当天使用分钟数
 * height: 柱高(vp)
 */
interface BarItem {
  key: string
  label: string
  minutes: number
  height: number
}

/**
 * 按规则分组的一行
 * ruleId: 规则 ID
 * name: 规则名,已被移除为空串
 * count: 打开次数
 * minutes: 使用分钟数
 */
interface RuleRow {
  ruleId: string
  name: string
  count: number
  minutes: number
}

/**
 * 最近会话的一行
 * id: 会话 ID
 * name: 规则名,已被移除为空串
 * mode: 会话模式
 * status: 结束状态
 * startedAt: 开始时间
 * minutes: 使用分钟数
 * goalText: 目标文字
 */
interface RecentRow {
  id: string
  name: string
  mode: string
  status: string
  startedAt: number
  minutes: number
  goalText: string
}

/** 统计页:今天 / 最近 7 天 / 最近 30 天的打开次数、花费时间、每日走势、按规则分组与最近会话 */
@Component
export struct StatsTab {
  // 键与 AppController 的 STORAGE_REV 一致,状态变化时重新统计
  @StorageProp('fgRev') @Watch('reload') rev: number = 0
  @State days: number = 7
  @State totals: Totals = { count: 0, minutes: 0, expired: 0 }
  @State bars: BarItem[] = []
  @State ruleRows: RuleRow[] = []
  @State recent: RecentRow[] = []

  aboutToAppear(): void {
    this.reload()
  }

  reload(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const state = controller.getState()
    const now = Date.now()
    const tz = controller.timezoneOffsetMin()
    const all: Session[] = state.sessions.slice()
    for (const rule of state.rules) {
      const runtime: RuleRuntime | undefined = state.runtime[rule.id]
      if (runtime !== undefined && runtime.session !== undefined) all.push(runtime.session)
    }
    const scoped: Session[] = withinDays(all, now, tz, this.days)
    this.totals = totalsOf(scoped, now)
    this.bars = this.barsOf(dailyBuckets(scoped, now, tz, this.days))
    this.ruleRows = this.rowsOf(perRuleTotals(scoped, state.rules, now))
    this.recent = this.recentOf(scoped, state.rules, now)
  }

  private barsOf(buckets: DayBucket[]): BarItem[] {
    let peak = 1
    for (const b of buckets) {
      if (b.minutes > peak) peak = b.minutes
    }
    const out: BarItem[] = []
    for (let i = 0; i < buckets.length; i++) {
      const b = buckets[i]
      const scaled = Math.round((b.minutes / peak) * BAR_MAX_HEIGHT)
      const showLabel = buckets.length <= 7 || i % 6 === 0 || i === buckets.length - 1
      out.push({
        key: b.day,
        label: showLabel ? b.day.substring(5) : '',
        minutes: b.minutes,
        height: b.minutes > 0 ? Math.max(3, scaled) : 1,
      })
    }
    return out
  }

  private rowsOf(groups: RuleTotals[]): RuleRow[] {
    const out: RuleRow[] = []
    for (const g of groups) {
      out.push({ ruleId: g.ruleId, name: g.name, count: g.totals.count, minutes: g.totals.minutes })
    }
    return out
  }

  private recentOf(sessions: Session[], rules: GuardRule[], now: number): RecentRow[] {
    const sorted = sessions.slice().sort((a: Session, b: Session) => b.startedAt - a.startedAt)
    const out: RecentRow[] = []
    for (const s of sorted) {
      if (out.length >= RECENT_MAX) break
      let name = ''
      for (const rule of rules) {
        if (rule.id === s.ruleId) name = rule.name
      }
      out.push({
        id: s.id,
        name: name,
        mode: s.mode,
        status: s.status,
        startedAt: s.startedAt,
        minutes: Math.round(usedMs(s, now) / 60000),
        goalText: s.goalText ?? '',
      })
    }
    return out
  }

  private setDays(days: number): void {
    this.days = days
    this.reload()
  }

  private rangeLabel(days: number): Resource {
    if (days === 1) return $r('app.string.stats_range_today')
    if (days === 7) return $r('app.string.stats_range_7')
    return $r('app.string.stats_range_30')
  }

  build() {
    Column() {
      Text($r('app.string.tab_stats')).fontSize(24).fontWeight(FontWeight.Bold).width('100%').padding({ top: 12, bottom: 8 })
      Scroll() {
        Column({ space: 16 }) {
          Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
            ForEach(RANGE_DAYS, (d: number) => {
              Chip({
                label: this.rangeLabel(d),
                selected: this.days === d,
                onTap: () => {
                  this.setDays(d)
                },
              })
            }, (d: number) => `${d}_${this.days === d}`)
          }
          .width('100%')
          this.totalsCard()
          if (this.totals.count === 0) {
            Text($r('app.string.stats_empty')).fontSize(14).fontColor(COLOR_MUTED).width('100%').textAlign(TextAlign.Center).padding({ top: 24 })
          } else {
            if (this.days > 1) {
              this.chart()
            }
            this.ruleList()
            this.recentList()
          }
        }
        .width('100%')
        .padding({ bottom: 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
  }

  @Builder
  statBox(label: ResourceStr, value: ResourceStr) {
    Column({ space: 4 }) {
      Text(value).fontSize(20).fontWeight(FontWeight.Bold).fontColor(COLOR_PRIMARY)
      Text(label).fontSize(12).fontColor(COLOR_MUTED)
    }
    .layoutWeight(1)
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
  }

  @Builder
  totalsCard() {
    Row({ space: 8 }) {
      this.statBox($r('app.string.stats_opens'), `${this.totals.count}`)
      this.statBox($r('app.string.stats_total_time'), this.totalTimeText())
      this.statBox($r('app.string.stats_expired'), `${this.totals.expired}`)
    }
    .width('100%')
  }

  private totalTimeText(): string {
    const m = this.totals.minutes
    if (m < 60) return `${m} m`
    const rest = m % 60
    return rest === 0 ? `${Math.floor(m / 60)} h` : `${Math.floor(m / 60)} h ${rest} m`
  }

  @Builder
  chart() {
    Column({ space: 8 }) {
      Text($r('app.string.stats_daily')).fontSize(15).fontWeight(FontWeight.Medium)
      Row({ space: 2 }) {
        ForEach(this.bars, (bar: BarItem) => {
          Column({ space: 4 }) {
            Column()
              .width('100%')
              .height(bar.height)
              .borderRadius(3)
              .backgroundColor(bar.minutes > 0 ? COLOR_PRIMARY : '#D0D0D0')
            Text(bar.label).fontSize(9).fontColor(COLOR_MUTED).maxLines(1).height(12)
          }
          .layoutWeight(1)
          .justifyContent(FlexAlign.End)
        }, (bar: BarItem) => `${bar.key}_${bar.minutes}_${bar.height}`)
      }
      .width('100%')
      .height(BAR_MAX_HEIGHT + 20)
      .alignItems(VerticalAlign.Bottom)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  ruleList() {
    Column({ space: 8 }) {
      Text($r('app.string.stats_per_rule')).fontSize(15).fontWeight(FontWeight.Medium)
      ForEach(this.ruleRows, (row: RuleRow) => {
        Row({ space: 8 }) {
          Text(row.name.length > 0 ? row.name : $r('app.string.stats_rule_deleted')).fontSize(14).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text($r('app.string.fmt_times', row.count)).fontSize(13).fontColor(COLOR_MUTED)
          Text(durationRes(row.minutes)).fontSize(13).fontColor(COLOR_MUTED)
        }
        .width('100%')
      }, (row: RuleRow) => `${row.ruleId}_${row.count}_${row.minutes}`)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  recentList() {
    Column({ space: 8 }) {
      Text($r('app.string.stats_recent')).fontSize(15).fontWeight(FontWeight.Medium)
      ForEach(this.recent, (row: RecentRow) => {
        Column({ space: 2 }) {
          Row({ space: 8 }) {
            Text(row.name.length > 0 ? row.name : $r('app.string.stats_rule_deleted')).fontSize(14).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(durationRes(row.minutes)).fontSize(13).fontColor(COLOR_MUTED)
          }
          .width('100%')
          Row({ space: 8 }) {
            Text(dateTimeText(row.startedAt)).fontSize(12).fontColor(COLOR_MUTED)
            Text(modeRes(row.mode === 'goal' ? 'goal' : 'time')).fontSize(12).fontColor(COLOR_MUTED)
            Text(sessionStatusRes(row.status)).fontSize(12).fontColor(COLOR_MUTED)
          }
          if (row.goalText.length > 0) {
            Text(row.goalText).fontSize(12).fontColor(COLOR_MUTED).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
      }, (row: RecentRow) => `${row.id}_${row.status}_${row.minutes}`)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }
}
