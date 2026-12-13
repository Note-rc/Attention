// 守护扩展实现的占位。guard 产物用 src/guard/ets/timeguard 下的同名文件覆盖它(继承 TimeGuardExtensionAbility);
// soft 产物没有扩展声明,这个类不会被系统使用,也不依赖 Screen Time Guard Kit。
export default class GuardExtension {}
