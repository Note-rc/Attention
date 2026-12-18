import fsmVectorTest from './FsmVectors.test'
import guardPlanTest from './GuardPlan.test'
import guardWantTest from './GuardWant.test'
import mergeVectorTest from './MergeVectors.test'
import validateTest from './Validate.test'
import ruleActionsTest from './RuleActions.test'
import guardInboxTest from './GuardInbox.test'
import legacyTest from './Legacy.test'
import ruleDraftTest from './RuleDraft.test'
import statsTest from './Stats.test'
import routeTest from './Route.test'
import logTest from './Log.test'

// Hypium 本地单测入口:在宿主机上运行,不需要真机、不需要华为账号。
// 向量数据由 harmony/scripts/sync-vectors.py 从 docs/spec/test-vectors 生成。
export default function testsuite(): void {
  fsmVectorTest()
  mergeVectorTest()
  validateTest()
  guardPlanTest()
  guardWantTest()
  ruleActionsTest()
  guardInboxTest()
  legacyTest()
  ruleDraftTest()
  statsTest()
  routeTest()
  logTest()
}
