#!/usr/bin/env python3
"""把 docs/spec/test-vectors 下的共享向量生成为 ArkTS 常量,供 Hypium 本地单测使用。

Hypium 本地单测在宿主机上运行,没有应用沙箱可读文件,所以把向量 JSON 内联成字符串常量。
向量源文件始终是 docs/spec/test-vectors/*.json,生成结果不要手改。

用法:
    python3 harmony/scripts/sync-vectors.py          # 重新生成
    python3 harmony/scripts/sync-vectors.py --check  # 只检查生成结果是否最新,过期时以非 0 退出
"""

import json
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VECTOR_DIR = ROOT / "docs" / "spec" / "test-vectors"
OUTPUT = ROOT / "harmony" / "core" / "src" / "test" / "vectors" / "VectorData.ets"

# (常量名, 向量文件)
VECTORS = [
    ("FSM_VECTOR", "fsm.json"),
    ("FSM_MANAGED_VECTOR", "fsm-managed.json"),
    ("MERGE_VECTOR", "merge.json"),
]


def render() -> str:
    lines = [
        "// 由 harmony/scripts/sync-vectors.py 生成,请勿手改。",
        "// 向量源文件:docs/spec/test-vectors/*.json;检查是否最新:python3 harmony/scripts/sync-vectors.py --check",
        "",
    ]
    for const_name, filename in VECTORS:
        data = json.loads((VECTOR_DIR / filename).read_text(encoding="utf-8"))
        minified = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
        # JSON 字符串字面量同时也是合法的 ArkTS 字符串字面量
        literal = json.dumps(minified, ensure_ascii=False)
        lines.append(f"/** {filename} 的 JSON 文本 */")
        lines.append(f"export const {const_name}: string = {literal}")
        lines.append("")
    return "\n".join(lines)


def main() -> int:
    content = render()
    if "--check" in sys.argv[1:]:
        current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if current != content:
            print(f"{OUTPUT.relative_to(ROOT)} 已过期,请运行 python3 harmony/scripts/sync-vectors.py", file=sys.stderr)
            return 1
        print("向量数据已是最新")
        return 0
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(content, encoding="utf-8")
    print(f"已生成 {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
