#!/usr/bin/env python3
"""检查 debug HAP 的权限与实际编入的守护实现,防止变体名正确而内容错误。"""
import argparse
import json
import zipfile

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("variant", choices=("soft", "guard"))
parser.add_argument("hap")
args = parser.parse_args()

with zipfile.ZipFile(args.hap) as archive:
    assert archive.testzip() is None, "HAP 文件损坏"
    profile = json.loads(archive.read("module.json"))
    assert profile["app"]["bundleName"] == "app.focusgate.harmony", "应用包名不匹配"
    permissions = {p["name"] for p in profile["module"].get("requestPermissions", [])}
    guarded = args.variant == "guard"
    assert ("ohos.permission.MANAGE_SCREEN_TIME_GUARD" in permissions) == guarded, "变体权限不匹配"
    extensions = {e["name"]: e for e in profile["module"].get("extensionAbilities", [])}
    assert ("TimeGuardExtAbility" in extensions) == guarded, "守护扩展声明与变体不匹配"
    if guarded:
        ext = extensions["TimeGuardExtAbility"]
        assert ext.get("type") == "screenTimeGuard", f"守护扩展类型不正确: {ext.get('type')}"
        actions = [a for s in ext.get("skills", []) for a in s.get("actions", [])]
        assert "action.ohos.timeGuard.listener" in actions, "守护扩展缺少监听 action"
    maps = json.loads(archive.read("ets/sourceMaps.map"))
    bindings = [source for info in maps.values() for source in info.get("sources", [])
                if "GuardBindingFactory.ets" in source]
    assert len(bindings) == 1, f"守护绑定缺失或重复: {bindings}"
    assert ("/src/guard/" in bindings[0]) == guarded, f"守护绑定来源不匹配: {bindings}"
    all_sources = [source for info in maps.values() for source in info.get("sources", [])]
    entries = [source for source in all_sources if source.endswith("/timeguard/TimeGuardExtAbility.ets")]
    implementations = [source for source in all_sources if source.endswith("/timeguard/GuardExtension.ets")]
    if guarded:
        # 入口在 main(srcEntry 只按 main 解析),实现必须是 guard 源集里的真实扩展而不是 main 的空占位
        assert len(entries) == 1 and "/src/main/" in entries[0], f"守护扩展入口缺失或重复: {entries}"
        assert len(implementations) == 1 and "/src/guard/" in implementations[0], f"守护扩展实现来源不匹配: {implementations}"
    else:
        # soft 没有扩展声明,占位文件不可达,不应被编入
        assert not entries and not implementations, f"soft 不应编入守护扩展: {entries + implementations}"
    assert bool(archive.read("ets/modules.abc")), "ArkTS 编译产物为空"

print(f"{args.variant} HAP 校验通过: 权限与编译源集匹配 ({args.hap})")
