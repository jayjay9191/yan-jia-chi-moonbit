#!/usr/bin/env python3
"""合并扩量批次 + 第一次复核结果到 data/pricing.json。

用法（项目根目录）：
    python3 scripts/merge_batches.py [--reverify-only] [--recheck2-only] [--recheck3-only] [--only <批次字母>]

步骤：
1. 读 data/pricing.json（唯一事实源）。
2. 给原始 20 条分配记录键 APV-0001..0020（按 JSON 顺序，追加不重排）
   与核验会话 20261108-A。
3. 应用 2026-11-15 第一次复核（会话 20261115-R1）：复核原始 20 条中
   带价的 11 条——6 条直接确认无变动并把 verified_at 更新到 2026-11-15，
   1 条涨价（智谱 GLM-5.1），4 条未看到价（原价不动、verified_at 不动）。
   复核结论来自实际重开官方页的记录，见 docs/verification-process.md。
4. 合并 /tmp/batch_*.json（A～F 批，文件不存在就跳过）：
   - 每条记录分配 key（按 A→F 顺序续排）与 session（20261115-A～F）；
   - history 默认为空；
   - 应用已确认的修正（见 BATCH_FIXES，如 D 批 Tabnine 降级为部分核验）。
5. 写盘前用 Python 镜像一遍 MoonBit 的全部验证规则（validate.mbt），
   有问题就报错退出、不写盘。
6. 写回 pricing.json，然后跑：
   python3 scripts/generate_data.py && python3 scripts/generate_tests.py

注意：本脚本不联网、不改状态口径；找不到价的记录保持“未核验到”留空。
"""

import argparse
import json
import re
from pathlib import Path
from urllib.parse import urlsplit

from generate_data import read_json

ROOT = Path(__file__).resolve().parent.parent
PRICING_JSON = ROOT / "data" / "pricing.json"
BATCH_DIR = Path("/tmp")
BATCH_LETTERS = ["A", "B", "C", "D", "E", "F", "G", "H", "I", "J", "K", "L", "M",
                "N", "O", "P", "Q", "R", "S", "T", "U", "V", "W", "X", "Y", "Z",
                "AA", "AB", "AC", "AD", "AE", "AF", "AG"]

RECHECK_DATE = "2026-11-15"
RECHECK_SESSION = "20261115-R1"

# 2026-11-15 第一次复核结论（实际重开官方页所得）。
# "bump": True = 价格确认无变动，verified_at 更新到复核日；
# "bump": False = 未看到价，原价与 verified_at 都不动。
REVERIFY = {
    "DeepSeek": {
        "bump": True,
        "change": "无变化",
        "note": "复核：价格与 2026-11-08 记录一致（flash $0.003/$0.006、$0.15/$0.30，输出 $0.6/$1.2；v4-pro $0.022/$0.044、$0.66/$1.32、$1.98/$3.96；Search/Fetch $0.75/1000 次）。",
    },
    "Claude / Anthropic": {
        "bump": True,
        "change": "无变化",
        "note": "复核：Pro $17/月（按年）/$20/月（按月）、Max $100/月、Ultra $200/月，与 2026-11-08 记录一致。",
    },
    "Grok / xAI": {
        "bump": True,
        "change": "无变化",
        "note": "复核：Plus $8/月、Premium $30/月、Super $100/月、Ultra $200/月、Team $30+/用户/月，与 2026-11-08 记录一致。",
    },
    "Midjourney": {
        "bump": True,
        "change": "无变化",
        "note": "复核：Basic $10/$8、Standard $30/$24、Pro $60/$48、Mega $120/$96，与 2026-11-08 记录一致。",
    },
    "Cursor": {
        "bump": True,
        "change": "无变化",
        "note": "复核：Plus $8/月、高级版 $30/月、Super $100/月、Ultra $200/月、Team $30+/用户/月，与 2026-11-08 记录一致（页面现为 Cursor+Grok 合并页）。",
    },
    "Copilot / Microsoft": {
        "bump": False,
        "change": "无变化",
        "note": "复核：含 Copilot 的 Business Premium $32/用户/月、Business Standard $23.50/用户/月与 2026-11-08 记录一致；附加价 $18/用户/月今日页未见。",
    },
    "智谱清言 / GLM": {
        "bump": True,
        "change": "涨价",
        "note": "复核：GLM-5.1 输入 ¥3.5→¥6（<32K）/¥8（≥32K）、输出 ¥12.5→¥24/¥28；GLM-5.3 不变（输入 ¥8、缓存命中 ¥2、输出 ¥28）；GLM-5.1-Flash 在今日价目表已无此名，同价 ¥0.8/¥2.8 现为 GLM-5.3-Flash。",
        "new_price": "API按量：GLM-5.3 输入 ¥8/1M tokens、缓存命中 ¥2、输出 ¥28；GLM-5.1 输入 ¥6/1M tokens（<32K）/¥8（≥32K）、输出 ¥24/¥28；GLM-5.3-Flash 输入 ¥0.8、输出 ¥2.8",
    },
    "Kimi / Moonshot AI": {
        "bump": False,
        "change": "未看到价",
        "note": "复核：首页仍无定价，platform.kimi.ai/docs/pricing 文本抓取无价目表；第三方指南引用的 Moonshot 官方价（kimi-k3.1-pro $2/$10 等）与 2026-11-08 记录一致，但非直接观测。",
    },
    "ChatGPT / OpenAI": {
        "bump": False,
        "change": "未看到价",
        "note": "复核：定价页文本抓取不含价格数字（JS 渲染）；多家第三方日文文章引用官方页与 2026-11-08 记录一致（Go JP¥1,400、Plus JP¥3,000、Pro JP¥16,800 起），但非直接观测。",
    },
    "Gemini / Google": {
        "bump": False,
        "change": "未看到价",
        "note": "复核：Google One 套餐页今日文本无任何价格（仅免费 15GB 显示 0 USD）。",
    },
    "海螺 AI / MiniMax": {
        "bump": False,
        "change": "未看到价",
        "note": "复核：首页今日未见定价，2026-11-08 的“低至 ¥42 每月”按钮未再出现。",
    },
}

# 2026-11-15 第二次复核（会话 20261115-R2）：复核 R1 未覆盖的 121 条
# 已核验/部分核验记录（94 条已核验 + 27 条部分核验），逐个重开官方页比对。
# 结论来自 /tmp/recheck_R2_part{1..4}_result.json（4 个复核组实测），应用时幂等。
# bump 规则与 R1 一致：确认无变动/价格变动/下架 → verified_at 更新到复核日；
# 未看到价 → 原价与 verified_at 都不动。
RECHECK2_SESSION = "20261115-R2"
RECHECK2_DATE = "2026-11-15"
RECHECK2_FILES = [
    "/tmp/recheck_R2_part1_result.json",
    "/tmp/recheck_R2_part2_result.json",
    "/tmp/recheck_R2_part3_result.json",
    "/tmp/recheck_R2_part4_result.json",
]

# R2 复核确认记录价与官网完整价目表逐字一致、原先“部分核验”的原因已不存在，
# 状态升级为已核验（价格本身不变，只改 status；Baseten 不在此列——它页面的
# 新增价目在 note 里语义不完整，无法逐字写进 paid_price，维持部分核验）。
STATUS_UPGRADES = {"DeepInfra", "Salesforce Einstein"}

# 2026-11-15 第三次复核（会话 20261115-R3）：第一组重开 R2 的 34 条
# “未看到价”（多为 429 撞上）；第二组复核 63 条部分核验 + 15 条已核验抽样。
# 结论来自 /tmp/recheck_R3_part1_result.json 与
# /tmp/recheck_R3_part2_result.json（part2 另有备份
# ~/workspace/recheck_R3_part2_result.json），应用时幂等。
RECHECK3_SESSION = "20261115-R3"
RECHECK3_DATE = "2026-11-15"
RECHECK3_FILES = [
    "/tmp/recheck_R3_part1_result.json",
    "/tmp/recheck_R3_part2_result.json",
]


def record_recheck(tool: dict, observation: dict, *, bump: bool) -> tuple[bool, bool]:
    """Store the original observation. Only a current observation may update the live quote."""
    day = observation["date"]
    change = observation["change"]
    if change not in CHANGES:
        print(f"跳过不明变动类型：{tool['key']} {change}")
        return False, False
    history = tool.setdefault("history", [])
    current = day >= tool["verified_at"] and not any(
        item["date"] > day and item["change"] in {"涨价", "降价", "新档位", "下架"}
        for item in history
    )
    if change in ("涨价", "降价"):
        if current and not observation["old_price"].strip():
            observation["old_price"] = tool["paid_price"]
        old_price = observation["old_price"].strip()
        new_price = observation["new_price"].strip()
        if not old_price or not new_price or old_price == new_price:
            print(f"跳过缺少原始涨降价证据的复核：{tool['key']} {day}")
            return False, False
        if current:
            tool["paid_price"] = observation["new_price"]
    history.append(observation)
    if current and bump and change != "未看到价":
        tool["verified_at"] = day
    return True, current


def apply_recheck3(tools: list) -> int:
    """应用第三次复核结论，返回新增轨迹条数。幂等：同一会话只记一次。
    part2 里 upgrade=true 且 change 为“无变化”的记录，状态升为已核验
    （价格本身不变；Tana 在 part1 与 part2 各出现一次，第二次按会话去重跳过）。"""
    by_key = {t["key"]: t for t in tools}
    applied = 0
    for path in RECHECK3_FILES:
        p = Path(path)
        if not p.exists():
            alt = Path("/home/hatch/workspace") / p.name
            p = alt if alt.exists() else p
        if not p.exists():
            print(f"跳过 {path}（不存在）")
            continue
        results = read_json(p)["results"]
        for r in results:
            t = by_key.get(r["key"])
            if t is None:
                print(f"跳过未知记录键：{r['key']}（{r['name']}）")
                continue
            if t["name"] != r["name"]:
                print(f"跳过名字不符：{r['key']} 表里是 {t['name']}，复核写的是 {r['name']}")
                continue
            if any(h.get("session") == RECHECK3_SESSION for h in t.get("history", [])):
                continue
            entry = {
                "date": RECHECK3_DATE,
                "session": RECHECK3_SESSION,
                "change": r["change"],
                "old_price": r.get("old_price", ""),
                "new_price": r.get("new_price", ""),
                "note": "复核：" + r.get("note", ""),
            }
            added, current = record_recheck(t, entry, bump=r.get("bump", False))
            if not added:
                continue
            if current and r.get("upgrade") and r["change"] == "无变化":
                t["status"] = "verified"
                print(f"升级：{t['name']} 部分核验 → 已核验（复核确认记录价与官网完整价目表逐字一致）")
            applied += 1
        print(f"应用 {path}：累计新增轨迹 {applied} 条")
    return applied


# 2026-11-16 第四次复核（会话 20261116-R4）：第一组 128 条部分核验 + AE 暂扣 6 条；
# 第二组 APV-0001～0500 的 182 条未核验到；第三组 APV-0501～0999 的 287 条未核验到。
# 结论来自 /tmp/recheck_R4_part{1,2,3}_result.json（/tmp 被清空时用 ~/workspace 下的备份）。
RECHECK4_SESSION = "20261116-R4"
RECHECK4_DATE = "2026-11-16"
RECHECK4_FILES = [
    "/tmp/recheck_R4_part1_result.json",
    "/tmp/recheck_R4_part2_result.json",
    "/tmp/recheck_R4_part3_result.json",
]

# part3 有 36 条 status 写了中文（已核验/部分核验），归一化成英文口径。
STATUS_CN = {"已核验": "verified", "部分核验": "partial", "未核验到": "unverified"}
# The stored record was renamed after the R4 observation was collected.
R4_PRIOR_NAMES = {"APV-0884": ("Táve", "Táve (现 VSCO Workspace)")}


def apply_recheck4(tools: list) -> int:
    """应用第四次复核结论，返回新增轨迹条数。幂等：同一会话只记一次。
    - part1 的 AE-* 键按名字匹配；AE 6 条不在 JSON 里（从未合入），
      且本次仍未看到价，无可附加的记录，跳过（总数仍为 1000，不变 1006）。
    - change 新档位：首次核验到价，按结果里的新价字段完整写回并改状态
      （中文状态先归一化；二手转述来源的即使标已核验也只给部分核验，
      只有 Bettermode 一条命中此规则；reachable 写“未直接打开”的 22 条
      统一归一化为“能打开”——官网页均已找到/打开，来源以 note 为准；
      DappRadar 的质押押金不是现金订阅价，改记未看到价）。
    - change 下架：只追加轨迹 + bump，不动 paid_price/status（沿用 R2 Cline 的先例）。
    - upgrade=true 且 change 为“无变化”：部分核验升已核验（沿用 R3 的规则）。
    - 只接受准确名称或有记录键和前后名称证据的已知改名。"""
    by_key = {t["key"]: t for t in tools}
    by_name = {t["name"]: t for t in tools}
    applied = 0
    for path in RECHECK4_FILES:
        p = Path(path)
        if not p.exists():
            alt = Path("/home/hatch/workspace") / p.name
            p = alt if alt.exists() else p
        if not p.exists():
            print(f"跳过 {path}（不存在）")
            continue
        results = read_json(p)["results"]
        for r in results:
            t = by_key.get(r["key"])
            if t is None and r["key"].startswith("AE-"):
                t = by_name.get(r["name"])
            if t is None:
                print(f"跳过未知记录键：{r['key']}（{r['name']}）")
                continue
            known_rename = (r["name"], t["name"]) == R4_PRIOR_NAMES.get(t["key"])
            if not r["name"].strip() or (t["name"] != r["name"] and not known_rename):
                print(f"跳过名字不符：{r['key']} 表里是 {t['name']}，复核写的是 {r['name']}")
                continue
            if t["name"] != r["name"]:
                print(f"名字已改名仍接受：{r['key']} 表里是 {t['name']}，复核写的是 {r['name']}")
            if any(h.get("session") == RECHECK4_SESSION for h in t.get("history", [])):
                continue
            # DappRadar 的“价格”是质押押金（30,000 RADAR，可解质押），不是现金
            # 订阅价：不记为付费价，改记未看到价（只追加轨迹，不改状态/价格）。
            if r["key"] == "APV-0996" and r["change"] == "新档位":
                print("修正：DappRadar 质押押金不是现金订阅价，改记未看到价")
                t.setdefault("history", []).append({
                    "date": RECHECK4_DATE,
                    "session": RECHECK4_SESSION,
                    "change": "未看到价",
                    "old_price": "",
                    "new_price": "",
                    "note": "复核：官网博客称 PRO 需质押至少 30,000 RADAR（可解质押），属于质押押金、不是现金订阅价，故不记为付费价；仍记未看到价。",
                })
                applied += 1
                continue
            # 货币字段只写口径代码，括号里的说明（如“欧洲客户欧元计价”）
            # 归 note；若 note 里还没有这句，补进去，不丢信息。
            # 注意：必须在 entry 生成前做，entry 的 note 取自 r。
            if r["change"] == "新档位":
                cur = r.get("currency", "")
                if "（" in cur or "(" in cur:
                    code = cur.split("（")[0].split("(")[0].strip()
                    inner = cur[len(code):].strip("（）()")
                    if inner and inner[:6] not in r.get("note", ""):
                        r = {**r, "note": r.get("note", "") + "；货币口径：" + inner}
                    print(f"归一化货币：{t['name']} {cur} → {code}")
                    r = {**r, "currency": code}
            entry = {
                "date": RECHECK4_DATE,
                "session": RECHECK4_SESSION,
                "change": r["change"],
                "old_price": r.get("old_price", ""),
                "new_price": r.get("new_price", ""),
                "note": "复核：" + r.get("note", ""),
            }
            if r["change"] == "新档位":
                new_status = STATUS_CN.get(r.get("status", ""), r.get("status", ""))
                if new_status not in ("verified", "partial") or not r.get("paid_price", "").strip():
                    print(f"跳过缺少有效报价或核验状态的新档位：{t['key']}")
                    continue
                if new_status == "verified" and ("转述" in r.get("note", "") or "非官网" in r.get("note", "")):
                    print(f"降级：{t['name']} 二手转述来源不升已核验，只给部分核验")
                    new_status = "partial"
                # reachable 写“未直接打开”是 part3 的口径偏差：这些记录的官网页
                # 均已找到/打开（官方定价页、帮助页、博客或官方域名片段），金额未在
                # 定价页渲染、或来自已注明来源的转述；按本项目既定口径（片段核验
                # 的页面也记能打开，见验证流程文档 §2），统一记“能打开”，
                # 来源以 note 为准。
                if r.get("reachable") == "未直接打开":
                    print(f"归一化 reachable：{t['name']} 未直接打开 → 能打开（官网页已找到，来源见 note）")
                    r = {**r, "reachable": "能打开"}
                entry["new_price"] = r["paid_price"]
            added, current = record_recheck(t, entry, bump=r.get("bump", False))
            if not added:
                continue
            if current and r["change"] == "新档位":
                for field in ("paid_price", "currency", "billing", "reachable", "free_tier", "student_discount"):
                    if field in r:
                        t[field] = r[field]
                t["status"] = new_status
            if current and r.get("upgrade") and r["change"] == "无变化":
                t["status"] = "verified"
            applied += 1
        print(f"应用 {path}：累计新增轨迹 {applied} 条")
    return applied


# 2026-11-18 第五次复核（会话 20261118-R5）：复核目前状态为“已核验”的
# 110 条，按上次核验日期最旧优先（2026-11-08 的 2 条 + 2026-11-15 的 108 条）。
# 结论来自 /tmp/recheck_R5_result.json（/tmp 被清空时用 ~/workspace 下的备份）。
# 94 条无变化（bump：verified_at 更新到 2026-11-18），16 条未看到价
# （bump=false：原价与 verified_at 都不动）；涨价/降价/下架均为 0；
# 全程无 429 限流；唯一一次抓取失败是 Comate（上游错误，未重试，记未看到价）。
RECHECK5_SESSION = "20261118-R5"
RECHECK5_DATE = "2026-11-18"
RECHECK5_FILES = [
    "/tmp/recheck_R5_result.json",
]


def apply_recheck5(tools: list) -> int:
    """应用第五次复核结论，返回新增轨迹条数。幂等：同一会话只记一次。
    - change 只有两种：无变化（bump，verified_at 更新到复核日）与
      未看到价（不 bump，原价与 verified_at 都不动）。
    - 无涨价/降价/下架/新档位；upgrade 字段未使用（样本全为已核验状态）。"""
    by_key = {t["key"]: t for t in tools}
    applied = 0
    for path in RECHECK5_FILES:
        p = Path(path)
        if not p.exists():
            alt = Path("/home/hatch/workspace") / p.name
            p = alt if alt.exists() else p
        if not p.exists():
            print(f"跳过 {path}（不存在）")
            continue
        results = read_json(p)["results"]
        for r in results:
            t = by_key.get(r["key"])
            if t is None:
                print(f"跳过未知记录键：{r['key']}（{r['name']}）")
                continue
            if t["name"] != r["name"]:
                print(f"跳过名字不符：{r['key']} 表里是 {t['name']}，复核写的是 {r['name']}")
                continue
            if any(h.get("session") == RECHECK5_SESSION for h in t.get("history", [])):
                continue
            entry = {
                "date": RECHECK5_DATE,
                "session": RECHECK5_SESSION,
                "change": r["change"],
                "old_price": r.get("old_price", ""),
                "new_price": r.get("new_price", ""),
                "note": "复核：" + r.get("note", ""),
            }
            if r["change"] not in ("无变化", "未看到价"):
                print(f"跳过 R5 不支持的变动类型：{t['key']} {r['change']}")
                continue
            added, _ = record_recheck(t, entry, bump=r.get("bump", False))
            applied += int(added)
        print(f"应用 {path}：累计新增轨迹 {applied} 条")
    return applied


def apply_recheck2(tools: list) -> int:
    """应用第二次复核结论，返回新增轨迹条数。幂等：同一会话只记一次。"""
    by_key = {t["key"]: t for t in tools}
    applied = 0
    for path in RECHECK2_FILES:
        p = Path(path)
        if not p.exists():
            print(f"跳过 {path}（不存在）")
            continue
        results = read_json(p)["results"]
        for r in results:
            t = by_key.get(r["key"])
            if t is None:
                print(f"跳过未知记录键：{r['key']}（{r['name']}）")
                continue
            if t["name"] != r["name"]:
                print(f"跳过名字不符：{r['key']} 表里是 {t['name']}，复核写的是 {r['name']}")
                continue
            if any(h.get("session") == RECHECK2_SESSION for h in t.get("history", [])):
                continue
            entry = {
                "date": RECHECK2_DATE,
                "session": RECHECK2_SESSION,
                "change": r["change"],
                "old_price": r.get("old_price", ""),
                "new_price": r.get("new_price", ""),
                "note": "复核：" + r.get("note", ""),
            }
            added, current = record_recheck(t, entry, bump=r.get("bump", False))
            if not added:
                continue
            if current and t["name"] in STATUS_UPGRADES and r["change"] == "无变化":
                t["status"] = "verified"
                print(f"升级：{t['name']} 部分核验 → 已核验（复核确认记录价与官网完整价目表逐字一致）")
            applied += 1
        print(f"应用 {path}：累计新增轨迹 {applied} 条")
    return applied


# 批次合并时已确认的修正（key = 工具名）。
BATCH_FIXES = {
    # D 批：Tabnine 官方定价页已跳转至 Tricentis 联系页，实时页无价格；
    # $39/$59 只来自 2026-09-05 官网存档快照 → 降级为部分核验。
    "Tabnine": {
        "status": "partial",
        "note": "官网定价页已跳转至 Tricentis 联系页，实时页不显示价格；$39/$59 为 2026-09-05 官网定价页存档快照价，未在实时页确认。",
    },
    # D 批：v0 的价格直接来自官方文档页 v0.app/docs/pricing，注里写清来源。
    "v0": {
        "note": "官方文档页 v0.app/docs/pricing 直接给出定价：Plus $30/用户/月、Business $100/用户/月。",
    },
}

DATE_RE = re.compile(r"[0-9]{4}-[0-9]{2}-[0-9]{2}")
CHANGES = {"无变化", "涨价", "降价", "下架", "新档位", "未看到价"}


def valid_date(s: str) -> bool:
    if not DATE_RE.fullmatch(s):
        return False
    y, m, d = int(s[0:4]), int(s[5:7]), int(s[8:10])
    if m < 1 or m > 12 or d < 1 or d > 31:
        return False
    leap = (y % 4 == 0 and y % 100 != 0) or y % 400 == 0
    days = [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
    return d <= days[m - 1]


def is_rate_only(price: str) -> bool:
    """纯费率价：只有百分比、没有固定金额（如 Patreon 平台费为收入的 10%）。
    货币符号检查不适用；货币按官网市场记 USD（先例：Klarna、Wise）。"""
    currency = r"[$¥€£₹]|\b(?:USD|JPY|CNY|EUR|GBP|CAD|AUD|SAR|INR|TWD|HKD|BRL|kr|AC)\b"
    return bool(re.search(r"[0-9]\s*%", price)) and not re.search(currency, price)


# 每种货币在付费价里应有的符号/标记，与 validate.mbt 的 currency_symbol 一致。
# R4 起口径为 11 种：kr 是 Mondly 页面原文（未注明是哪种克朗）；AC 是
# Anyscale Credits 计价单位（官网只给 AC 价、无美元换算）。
CURRENCY_SYMBOLS = {
    "USD": "$",
    "JPY": "¥",
    "CNY": "¥",
    "EUR": "€",
    "GBP": "£",
    "CAD": "$",
    "AUD": "$",
    "SAR": "SAR",
    "INR": "₹",
    "kr": "kr",
    "AC": "AC",
}


def has_https_source_host(source: str) -> bool:
    if not source.startswith("https://") or any(
        ch.isspace() or ch == "\\" or ord(ch) <= 31 or ord(ch) == 127 for ch in source
    ):
        return False
    try:
        url = urlsplit(source)
        return bool(url.hostname) and "@" not in url.netloc
    except ValueError:
        return False


def mirror_validate(tools: list) -> list:
    """Python 镜像 validate.mbt 的全部 14 项检查，返回问题列表。
    货币口径与 validate.mbt 的 currency_symbol 一致（R4 起 11 种）：
    USD/JPY/CNY/EUR/GBP/CAD/AUD/SAR/INR/kr/AC。"""
    issues = []
    seen_names = set()
    seen_keys = set()
    for t in tools:
        tag = f"《{t['name']}》"
        if not t.get("key", "").strip():
            issues.append(tag + "记录键 key 为空")
        elif t["key"] in seen_keys:
            issues.append("记录键 key 重复：" + t["key"])
        else:
            seen_keys.add(t["key"])
        if not t.get("session", "").strip():
            issues.append(tag + "核验会话 session 为空")
        if not t["name"].strip():
            issues.append(tag + "名字为空")
        elif t["name"] in seen_names:
            issues.append("名字重复：" + t["name"])
        else:
            seen_names.add(t["name"])
        if not has_https_source_host(t["pricing_url"]):
            issues.append(tag + "定价页 URL 必须是包含主机、无凭据的 HTTPS 地址")
        status = t["status"]
        if t["paid_price"] == "" and status != "unverified":
            issues.append(tag + "空价格 + 非未核验到 = 冒充")
        if t["paid_price"] != "" and status == "unverified":
            issues.append(tag + "有价格 + 未核验到 = 自相矛盾")
        if status == "unverified":
            if t["currency"] != "":
                issues.append(tag + "未核验到但货币非空")
            if t["billing"] != "":
                issues.append(tag + "未核验到但计费非空")
        else:
            symbol = CURRENCY_SYMBOLS.get(t["currency"])
            if symbol is None:
                issues.append(
                    tag + "货币不在 USD/JPY/CNY/EUR/GBP/CAD/AUD/SAR/INR/kr/AC 内：" + t["currency"]
                )
            elif symbol not in t["paid_price"] and not is_rate_only(t["paid_price"]):
                issues.append(tag + "货币是 " + t["currency"] + "，但付费价里没有 " + symbol + " 符号")
            if t["billing"] == "":
                issues.append(tag + "已核验/部分核验但计费为空")
        if not valid_date(t["verified_at"]):
            issues.append(tag + "verified_at 格式不对：" + t["verified_at"])
        if t["reachable"] not in ("能打开", "打不开", "受限"):
            issues.append(tag + "reachable 不在三档内：" + t["reachable"])
        if t["reachable"] in ("打不开", "受限") and status != "unverified":
            issues.append(tag + "页面打不开/受限却标已核验/部分核验")
        if not t["free_tier"].strip():
            issues.append(tag + "免费版为空")
        if not t["student_discount"].strip():
            issues.append(tag + "学生优惠为空")
        seen_sessions = set()
        for j, h in enumerate(t.get("history", [])):
            htag = f"{tag}第 {j + 1} 条变动轨迹"
            if not valid_date(h["date"]):
                issues.append(htag + "日期格式不对：" + h["date"])
            if h["change"] not in CHANGES:
                issues.append(htag + "变动类型不在 6 种以内：" + h["change"])
            session = h["session"].strip()
            if not session:
                issues.append(htag + "会话为空")
            elif session in seen_sessions:
                issues.append(htag + "会话重复：" + session)
            else:
                seen_sessions.add(session)
            if h["change"] in ("涨价", "降价"):
                if not h["old_price"] or not h["new_price"]:
                    issues.append(htag + "涨价/降价必须新旧价俱全")
                elif h["old_price"] == h["new_price"]:
                    issues.append(htag + "涨价/降价新旧价相同：假轨迹")
    return issues


def apply_reverify(tools: list) -> None:
    for t in tools:
        name = t["name"]
        if "key" not in t:
            t["key"] = ""
        if "session" not in t:
            t["session"] = "20261108-A"
        if "history" not in t:
            t["history"] = []
        if name in REVERIFY:
            # 幂等：同一会话的复核条目只记一次，重复跑脚本不重复追加
            if any(
                h.get("session") == RECHECK_SESSION for h in t["history"]
            ):
                continue
            r = REVERIFY[name]
            entry = {
                "date": RECHECK_DATE,
                "session": RECHECK_SESSION,
                "change": r["change"],
                "old_price": r.get("old_price", ""),
                "new_price": r.get("new_price", ""),
                "note": r["note"],
            }
            record_recheck(t, entry, bump=r["bump"])


def merge_batches(tools: list, only: str | None = None) -> int:
    """合并 /tmp/batch_*.json，返回新增条数。
    only 指定单个批次字母（如 "A"）时只合并该批。"""
    existing = {t["name"] for t in tools}
    added = 0
    next_key = 1 + max(
        (int(match[1]) for row in tools if (match := re.fullmatch(r"APV-([0-9]+)", row.get("key", "")))),
        default=0,
    )
    letters = [only] if only else BATCH_LETTERS
    for letter in letters:
        path = BATCH_DIR / f"batch_{letter}.json"
        if not path.exists():
            print(f"跳过 {path}（不存在）")
            continue
        batch = read_json(path)
        batch_tools = batch["tools"] if isinstance(batch, dict) else batch
        for t in batch_tools:
            name = t["name"]
            if name in existing:
                print(f"跳过重复工具：{name}（已在表里）")
                continue
            if name in BATCH_FIXES:
                fix = BATCH_FIXES[name]
                t.update(fix)
                print(f"修正：{name} → {fix}")
            t["key"] = f"APV-{next_key:04d}"
            t["session"] = f"20261115-{letter}"
            t.setdefault("history", [])
            tools.append(t)
            existing.add(name)
            next_key += 1
            added += 1
        print(f"合并 {letter} 批：{len(batch_tools)} 条，累计新增 {added} 条")
    return added


def main() -> int:
    parser = argparse.ArgumentParser(description="合并定价扩量与复核批次")
    selection = parser.add_mutually_exclusive_group()
    handlers = [apply_reverify, apply_recheck2, apply_recheck3, apply_recheck4, apply_recheck5]
    for flag, handler in zip(("reverify", "recheck2", "recheck3", "recheck4", "recheck5"), handlers, strict=True):
        selection.add_argument(f"--{flag}-only", dest="recheck", action="store_const", const=handler)
    selection.add_argument("--only", type=str.upper, choices=BATCH_LETTERS, help="指定一个扩量批次")
    args = parser.parse_args()
    data = read_json(PRICING_JSON)
    tools = data["tools"]
    # 先给原始 20 条分配 key（按当前 JSON 顺序）
    for i, t in enumerate(tools):
        if not t.get("key"):
            t["key"] = f"APV-{i + 1:04d}"
    selected = [args.recheck] if args.recheck else handlers
    recheck_added = sum(handler(tools) or 0 for handler in selected)
    added = merge_batches(tools, only=args.only) if args.recheck is None else 0
    issues = mirror_validate(tools)
    if issues:
        print(f"镜像校验发现 {len(issues)} 个问题，不写盘：")
        for issue in issues:
            print("  - " + issue)
        return 1
    PRICING_JSON.write_text(
        json.dumps(data, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )
    from collections import Counter

    print(f"写盘完成：共 {len(tools)} 条（扩量 {added} 条，R2–R5 新增复核轨迹 {recheck_added} 条）")
    print(f"状态：{dict(Counter(t['status'] for t in tools))}")
    print(f"history 总条数：{sum(len(t.get('history', [])) for t in tools)}")
    print("下一步：python3 scripts/generate_data.py && python3 scripts/generate_tests.py")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
