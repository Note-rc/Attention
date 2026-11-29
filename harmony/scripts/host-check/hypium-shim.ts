type Fn = () => void
interface Case { name: string; fn: Fn; suite: string }
const cases: Case[] = []
let currentSuite = ''
export function describe(name: string, fn: Fn): void {
  const prev = currentSuite
  currentSuite = prev ? `${prev} > ${name}` : name
  fn()
  currentSuite = prev
}
export function it(name: string, _filter: number, fn: Fn): void { cases.push({ name, fn, suite: currentSuite }) }
class Assertion {
  constructor(private v: unknown) {}
  assertEqual(e: unknown): void { if (this.v !== e) throw new Error(`assertEqual: expected ${JSON.stringify(e)} but got ${JSON.stringify(this.v)}`) }
  assertTrue(): void { if (this.v !== true) throw new Error(`assertTrue: got ${JSON.stringify(this.v)}`) }
  assertFalse(): void { if (this.v !== false) throw new Error(`assertFalse: got ${JSON.stringify(this.v)}`) }
}
export function expect(v: unknown): Assertion { return new Assertion(v) }
export function runAll(): number {
  let failed = 0
  for (const c of cases) {
    try { c.fn() } catch (e) { failed++; console.log(`FAIL ${c.suite} :: ${c.name}\n     ${(e as Error).message}`) }
  }
  console.log(`hypium-shim: ${cases.length - failed}/${cases.length} passed`)
  return failed
}
