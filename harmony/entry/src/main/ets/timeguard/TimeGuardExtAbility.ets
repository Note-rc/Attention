import Implementation from 'entry/ets/timeguard/GuardExtension'

// module.json5 的 srcEntry 只按 src/main 解析,这里是 guard 产物里扩展声明指向的入口,只做转发。
// 模块路径解析会让 guard 源集的 GuardExtension 覆盖 main 的占位,与 enforcer/GuardBindingFactory 的做法一致。
export default Implementation
