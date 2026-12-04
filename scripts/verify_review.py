"""Exercise the public CLI and measured second-review cases."""
import argparse
import json
from datetime import date, timedelta
from decimal import Decimal
import re
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TIE_QUOTE = "Pro $10/用户/月；Pro $60/用户/年"
UNSUPPORTED_FIXED_QUOTES = (
    "USD 11/month 无需按半年扣款",
    "标准价 USD 11/month，按半年扣款另有折扣（折后价待询）",
    "USD 10/month plus mandatory usage charges",
    "USD 10/API call/month",
)


def run(*args, success=True):
    result = subprocess.run(["moon", "run", "cmd/main", "--", *args], cwd=ROOT,
                            capture_output=True, text=True, encoding="utf-8", timeout=90)
    assert result.returncode == (0 if success else 2), result.stdout + result.stderr
    return result.stdout


def verify_budget_failure_status():
    assert "用法" in run("budget", success=False)
    assert "席位数" in run("budget", "0", "USD 10/month", "USD 20/month", success=False)
    assert "无法比较预算" in run(
        "budget", "1", "Tier 2 billed monthly in USD", "USD 20/month", success=False)


def verify_budget_requires_known_fixed_terms(quote):
    output = run("budget", "1", quote, "USD 25/month", success=False)
    assert "无法比较预算" in output and "首次扣款" not in output, output


def verify_annual_budget_with_monthly_reports():
    output = run("budget", "1", "USD 120/year including monthly reports", "USD 25/month")
    assert "报价 A 首次扣款 120.00，12 个月 120.00" in output, output


def verify_monthly_seat_topups_require_flexible_commitment():
    quote = ("Pro USD 10/seat/month with a two-year commitment; "
             "Pro USD 96/seat/year")
    assert run("seat-plan", "Pro", "0,0,0,0,0,0,0,0,0,0,0,1", quote,
               success=False) == ""


def verify_quote_prefix_preserves_plan_and_unit():
    result = json.loads(run("compare-quotes", "Pro per user USD 10/month",
                            "Pro per user USD 20/month"))
    assert result["before_issues"] == result["after_issues"] == [], result
    change, = result["changes"]
    assert (change["plan"], change["kind"], change["before_per_seat"],
            change["after_per_seat"], change["year_delta"]) == (
        "Pro", "amount-changed", True, True, "12000"), change
    lower_bound = json.loads(run("compare-quotes", "Pro per user USD 10/month 起",
                                 "Pro per user USD 20/month"))
    assert lower_bound["before_issues"] and lower_bound["changes"] == [], lower_bound


def verify_semiannual_debit():
    for text in ("USD 11/seat/month 每半年付一次", "USD 66/seat/半年"):
        output = run("budget", "2", text, "USD 96/seat/year")
        assert "报价 A 首次扣款 132.00，12 个月 264.00" in output, output
    output = run("budget", "1", "USD 11/seat/month 按半年扣款", "USD 96/seat/year")
    assert "报价 A 首次扣款 66.00，12 个月 132.00" in output, output
    assert "报价 B 首次扣款 96.00，12 个月 96.00" in output, output


def verify_same_plan_contract_options():
    flexible = "USD 15/seat/month"
    committed = "USD 12/seat/month annual contract billed monthly"
    prepaid = "USD 120/seat/year"
    before = f"Pro {flexible}; Pro {committed}; Pro {prepaid}"
    after = f"Pro {prepaid}; Pro {committed}; Pro USD 16/seat/month"
    result = json.loads(run("compare-quotes", before, after))
    assert result["before_issues"] == result["after_issues"] == [], result
    change, = result["changes"]
    assert (change["plan"], change["kind"], change["before_quote"],
            change["after_quote"], change["year_delta"]) == (
        "Pro", "amount-changed", flexible, "USD 16/seat/month", "1200"), change

    demand = ",".join(["1"] * 12)
    plan = json.loads(run("seat-plan", "Pro", demand, before))
    assert (plan["monthly_only"], plan["annual_only"], plan["best_total"]) == (
        "18000", "12000", "12000"), plan


def verify_real_quote_chain():
    tools = {entry["name"]: entry for entry in
             json.loads((ROOT / "data/pricing.json").read_text(encoding="utf-8"))["tools"]}
    for name in ("Tana", "Midjourney"):
        source = tools[name]
        history = source["history"]
        chain = json.loads(run("quote-chain", name))
        assert (chain["key"], chain["source_url"]) == (source["key"], source["pricing_url"])
        assert [row["session"] for row in chain["sessions"]] == [row["session"] for row in history]
        assert [row["date"] for row in chain["sessions"]] == [row["date"] for row in history]
        available = [False, True, True, False, False] if name == "Tana" else [False, True, True, True]
        assert [row["available"] for row in chain["sessions"]] == available
        adjacent = [link for link in chain["links"] if link["kind"] == "adjacent-sessions"]
        assert len(adjacent) == len(history) - 1
        assert all((link["before_session"], link["after_session"]) == (a["session"], b["session"])
                   for link, a, b in zip(adjacent, history, history[1:]))
        assert (adjacent[0]["status"], adjacent[0]["comparable_options"], adjacent[0]["changes"]) == ("gap", 0, [])
        if name == "Tana":
            assert history[0]["change"] == "未看到价" and not history[0]["new_price"]
            a, b = history[1]["old_price"], history[1]["new_price"]
            assert b == history[2]["new_price"]
            latest = history[-1]
            assert latest["session"] == "20261130-R6-EXT" and latest["change"] == "新档位"
            assert "年付折算 $15/成员/月" in latest["new_price"]
            assert (adjacent[-1]["status"], adjacent[-1]["comparable_options"]) == ("gap", 0)
            delta = int((Decimal(re.search(r"\$([\d.]+)", b)[1]) -
                         Decimal(re.search(r"\$([\d.]+)", a)[1])) * 1200)
            change_edge = next(link for link in chain["links"] if link["before_session"] == history[1]["session"]
                               and link["after_session"] == history[1]["session"])
            assert change_edge["kind"] == "within-session" and change_edge["comparable_options"] == 1
            assert change_edge["status"] == "changed"
            change, = change_edge["changes"]
            assert int(change["year_delta"]) == delta == -4800
            assert (change["before_source"], change["after_source"]) == (a, b)
            comparable = 1
        else:
            assert not history[0]["old_price"] and not history[0]["new_price"]
            def tariffs(raw):
                return [(plan, Decimal(month), Decimal(annual))
                        for plan, month, annual in re.findall(r"(Basic|Standard|Pro|Mega) \$([\d.]+)(?:/月按月、|/)\$([\d.]+)", raw)]
            first, last = tariffs(history[1]["old_price"]), tariffs(history[2]["new_price"])
            assert first == last and len(first) == 4
            comparable = 2 * len(first)
        assert (adjacent[1]["status"], adjacent[1]["comparable_options"], adjacent[1]["changes"]) == (
            "unchanged", comparable, [])
        expected = ("gap", 0, []) if name == "Tana" else ("unchanged", comparable, [])
        assert (adjacent[2]["status"], adjacent[2]["comparable_options"], adjacent[2]["changes"]) == expected
    print("PASS real quote chains recomputed from Tana and Midjourney source snapshots")


def verify_annual_contract_cashflow():
    # Adobe Creative Cloud Pro individual prices from the published change notice.
    monthly = Decimal("69.99")
    prepaid = Decimal("779.99")
    installments = "USD 69.99/month Annual contract, billed monthly"
    up_front = "USD 779.99/year Annual, prepaid"
    budget = run("budget", "1", installments, up_front)
    assert f"报价 A 首次扣款 {monthly:.2f}，12 个月 {monthly * 12:.2f}" in budget
    assert f"报价 B 首次扣款 {prepaid:.2f}，12 个月 {prepaid:.2f}" in budget
    for raw in ("USD 69.99/month annual plan", "USD 69.99/月（年度合约）"):
        ambiguous = run("budget", "1", raw, up_front, success=False)
        assert "付款周期不明确" in ambiguous and "首次扣款" not in ambiguous
    flexible = "USD 104.99/month billed monthly"
    assert "合约口径不同" in run("align", installments, "USD 69.99/month")
    assert "合约口径不同" in run("reprice", "1", flexible, installments, success=False)
    changed = json.loads(run("compare-quotes", "Pro " + flexible, "Pro " + installments))
    change, = changed["changes"]
    assert changed["before_issues"] == changed["after_issues"] == []
    assert change["kind"] == "basis-changed" and change.get("year_delta") is None
    # Adobe's separate teams offer lists these standard renewal rates per license.
    seat_quote = "Pro USD 99.99/user/month Annual contract, billed monthly; Pro USD 1199.88/user/year"
    demand = ",".join(["2"] * 6 + ["8"] * 6)
    assert run("seat-plan", "Pro", demand, seat_quote, success=False) == ""
    assert run("seat-risk", "Pro", demand, demand, seat_quote, success=False) == ""
    explicit_upfront = run("budget", "1", "USD 10/month paid one year upfront", "USD 20/month")
    assert "报价 A 首次扣款 120.00，12 个月 120.00" in explicit_upfront
    minimum_seats = "Pro USD 10/seat/month (minimum five seats); Pro USD 96/seat/year (minimum five seats)"
    demand = ",".join(["1"] * 12)
    refusal = subprocess.run(
        ["moon", "run", "cmd/main", "--", "seat-plan", "Pro", demand, minimum_seats],
        cwd=ROOT, capture_output=True, text=True, encoding="utf-8", timeout=90,
    )
    assert refusal.returncode == 2 and not refusal.stdout and "最低购席" in refusal.stderr, refusal
    print("PASS Adobe annual commitment, annual upfront debit and minimum seat boundaries")


def verify_real_storage_pricing():
    tools = {row["key"]: row for row in
             json.loads((ROOT / "data/pricing.json").read_bytes())["tools"]}
    voyage = tools["APV-0154"]
    assert voyage["pricing_url"] == "https://docs.voyageai.com/docs/pricing"
    rate = re.search(r"Files 存储 (\$([\d.]+)/GB/月)", voyage["paid_price"])
    assert rate is not None
    unit_price = Decimal(rate[2])
    assert unit_price * 10 == Decimal("0.50")
    assert unit_price * 100 == Decimal("5.00")
    for text in (rate[1], f"USD {unit_price} per GB per month",
                 f"USD {unit_price * 10} per 10 GB per month"):
        assert "按量计费" in run("normalize", text)
        refused = run("budget", "1", text, "USD 20/month", success=False)
        assert "按量计费" in refused and "首次扣款" not in refused
    for text in (f"Files {rate[1]}", f"Files per GB USD {unit_price}/month"):
        change = json.loads(run("compare-quotes", "Files USD 20/month", text))
        assert any("按量计费" in issue for issue in change["after_issues"])
        assert change["before_issues"] == change["changes"] == []

    zotero = tools["APV-0899"]
    assert zotero["pricing_url"] == "https://www.zotero.org/storage"
    fixed = re.search(r"2GB (\$([\d.]+)/年)", zotero["paid_price"])
    assert fixed is not None
    normalized = json.loads(run("classes-quote", f"2 GB {fixed[1]}", "--json"))
    assert normalized["issues"] == []
    tier, = normalized["classes"]
    assert tier["plan"] == "2 GB" and tier["members"][0]["quote"] == fixed[1]
    budget = run("budget", "1", fixed[1], "USD 60/year")
    annual = Decimal(fixed[2])
    assert f"报价 A 首次扣款 {annual:.2f}，12 个月 {annual:.2f}" in budget
    print("PASS recorded Voyage metered storage and Zotero fixed storage stay distinct")


def main():
    verify_budget_failure_status()
    for quote in UNSUPPORTED_FIXED_QUOTES:
        verify_budget_requires_known_fixed_terms(quote)
    verify_annual_budget_with_monthly_reports()
    verify_monthly_seat_topups_require_flexible_commitment()
    verify_quote_prefix_preserves_plan_and_unit()
    verify_semiannual_debit()
    verify_same_plan_contract_options()
    verify_real_quote_chain()
    verify_recheck_agenda()
    verify_annual_contract_cashflow()
    verify_real_storage_pricing()
    for quote in ("USD 20/month billed weekly", "USD 20/月每周扣款"):
        refused = run("budget", "1", quote, "USD 240/year", success=False)
        assert "不支持该付款周期" in refused and "首次扣款" not in refused
    labelled = run("budget", "1", "USD 20/month (weekly reports)", "USD 240/year")
    assert "报价 A 首次扣款 20.00，12 个月 240.00" in labelled
    print("PASS weekly payments are refused without rejecting a monthly plan with weekly reports")
    refused = run("budget", "1", "USD 20/month charged every hour", "USD 240/year", success=False)
    assert "不支持该付款周期" in refused and "首次扣款" not in refused
    labelled = run("budget", "1", "USD 20/month (hourly reports)", "USD 240/year")
    assert "报价 A 首次扣款 20.00，12 个月 240.00" in labelled
    print("PASS hourly payments are refused without rejecting a monthly plan with hourly reports")
    assert "用法" in run("help")
    tana = run("trajectory", "Tana")
    assert "-21%" in tana and "降价" in tana
    glm = run("trajectory", "智谱清言 / GLM")
    assert "逐档核对" in glm and "71%" not in glm and "129%" not in glm
    assert "已下架，停止复核，保留历史" in run("trajectory", "Tabnine")
    cline = run("trajectory", "Cline")
    assert cline.splitlines()[0] == "Cline | 保留原核验状态"
    assert "20261116-R4 | 下架" in cline and "20261130-R6-SCOPE | 新档位" in cline
    chatgpt = run("classes", "ChatGPT / OpenAI")
    assert "Business Standard | 2种写法 | 年付节省20%" in chatgpt, chatgpt
    assert "Business Premium | 2种写法 | 年付节省20%" in chatgpt, chatgpt
    summary = run("trajectory-summary")
    for label, count in (("无变化", 373), ("新档位", 260), ("涨价", 1),
                         ("降价", 3), ("下架", 7), ("未看到价", 432)):
        assert f"{label}：{count}" in summary
    # Actual annual charges from dated publisher-ledger captures.
    propstream = run("classes", "PropStream")
    assert all(line in propstream for line in (
        "Essentials | 2种写法 | 年付节省18%",
        "Pro | 2种写法 | 年付节省17%",
        "Elite | 2种写法 | 年付节省17%",
        "矛盾/待核对：0",
    )), propstream
    helioscope = run("classes", "HelioScope")
    assert all(line in helioscope for line in (
        "Basic | 2种写法 | 年付节省15%", "Pro | 2种写法 | 年付节省15%",
        "矛盾/待核对：0",
    )), helioscope
    nocodb = run("classes", "NocoDB")
    assert all(line in nocodb for line in (
        "Plus | 2种写法 | 年付节省20%", "Plus 无限席 | 2种写法 | 年付节省20%",
        "Business | 2种写法 | 年付节省20%", "Business 无限席 | 2种写法 | 年付节省20%",
        "Scale | 2种写法 | 年付节省17%", "矛盾/待核对：0",
    )), nocodb
    print("PASS official quotes preserve annual charges, licenses, and flat subscription scope")
    classes = run("classes", "Midjourney")
    assert "Midjourney：4类" in classes and classes.count("年付节省20%") == 4
    assert "矛盾/待核对：0" in classes
    assert "20261115-R1 | 0类 | 缺少" in classes
    assert "20261115-R3 | 4类" in classes and "20261118-R5 | 4类" in classes
    fresh = run("classes-quote", "Basic $10/月；Basic $96/年")
    assert "年付节省20%" in fresh and "矛盾/待核对：0" in fresh
    conflict = run("classes-quote", "Basic $96/年；Basic $96.01/年")
    assert "矛盾/待核对：1" in conflict and "9600 分与 9601 分" in conflict
    iso = run("classes-quote", "Basic USD 10/month; Basic USD 96/year")
    assert "年付节省20%" in iso and "矛盾/待核对：0" in iso
    invalid = run("classes-quote", "Basic -$10/月; Pro $1k/月")
    assert "输入报价：0类" in invalid and "矛盾/待核对：2" in invalid
    mixed = run("classes-quote", "Basic USD €10/月；Basic USD $96/年")
    assert "币种标记冲突" in mixed and "矛盾/待核对：1" in mixed and "年付节省20%" not in mixed
    reversed_pair = run("classes-quote", "Basic $8/月按年、$10/月按月；Standard $24/$30")
    assert "Standard | 2种写法 | 年付节省20%" in reversed_pair
    unlabelled = run("classes-quote", "Basic $10/月按月；Pro $8/月按年；Standard $30/$24")
    assert "简写缺少一致的月付/年付顺序：Standard $30/$24" in unlabelled
    ambiguous_cycle = run("classes-quote", "Basic USD 20/月/年")
    assert "计费周期冲突" in ambiguous_cycle and "输入报价：0类" in ambiguous_cycle
    real_cycle = run("classes-quote", "Basic USD 25/month; Basic USD 20/month billed annually")
    assert "年付节省20%" in real_cycle and "矛盾/待核对：0" in real_cycle
    # Grammarly Support lists $60 per member per quarter, equivalent to $20 a month.
    month = "Grammarly Pro USD 30/member/month"
    quarter = "USD 20/member/month billed quarterly"
    for quote in ("Grammarly Pro " + quarter,
                  "Grammarly Pro quarterly subscription USD 20/member/month",
                  "Grammarly Pro USD 20/member/month quarterly",
                  "Grammarly Pro USD 20/member/month billed  quarterly",
                  "Grammarly Pro USD 20/用户/月（按季度付）",
                  "Grammarly Pro USD 20/用户/月（每季度支付）",
                  "Grammarly Pro USD 60 semiannual",
                  "Grammarly Pro USD 20 bimonthly"):
        change = json.loads(run("compare-quotes", month, quote))
        assert "不支持该付款周期" in change["after_issues"][0]
        assert change["before_issues"] == change["changes"] == []
    assert "不支持该付款周期" in run("normalize", quarter)
    budget = run("budget", "2", "USD 30/member/month", quarter, success=False)
    assert "不支持该付款周期" in budget and "首次扣款" not in budget
    assert "不支持该付款周期" in run("reprice", "2", "USD 30/member/month", quarter, success=False)
    print("PASS unsupported billing periods are withheld from monthly/annual subscription comparisons")
    starting = run("classes-quote", "Basic from $10/月; Basic $96/年")
    assert "报价下限" in starting and "Basic | 1种写法" in starting and "年付节省20%" not in starting
    sign = run("classes-quote", "Basic -USD $10/month; Basic $96/year")
    assert "Basic | 1种写法" in sign and "矛盾/待核对：1" in sign
    introductory = run("classes-quote", "Basic 首月 $10/月; Basic $96/年")
    assert "首期报价" in introductory and "未能计算年付节省率" in introductory
    machine = json.loads(run("classes-quote", "跨平台 $10/月；跨平台 $96/年", "--json"))
    assert machine["schema_version"] == 1 and machine["history"] is None and machine["issues"] == []
    assert machine["classes"] == [
        {"plan": "跨平台", "annual_saving": 20, "members": [
            {"plan": "跨平台", "quote": "$10/月", "source": "跨平台 $10/月"},
            {"plan": "跨平台", "quote": "$96/年", "source": "跨平台 $96/年"},
        ]},
    ]
    conditional = json.loads(run("classes-quote", "Basic 首月 $10/月；Basic $96/年", "--json"))
    assert conditional["classes"][0]["annual_saving"] is None and len(conditional["issues"]) == 1
    stored = json.loads(run("classes", "Midjourney", "--json"))
    assert len(stored["classes"]) == 4 and not stored["history"]["complete"]
    assert stored["history"]["observed_stable"]
    assert stored["history"]["sessions"][0]["class_count"] == 0
    assert "缺少" in stored["history"]["sessions"][0]["detail"]
    assert "前次证据不可用" in stored["history"]["sessions"][1]["detail"]
    assert "逐套餐、逐付款周期核对，金额和口径一致" in stored["history"]["sessions"][2]["detail"]
    assert run("classes-quote", "", "--json", success=False) == ""
    comparison = json.loads(run(
        "compare-quotes", "Basic $10/月；Basic $96/年；Pro $20/月",
        "Basic $11/月；Basic $8/月按年；Pro €20/月"))
    assert comparison["before_issues"] == comparison["after_issues"] == []
    changes = {entry["plan"]: entry for entry in comparison["changes"]}
    assert set(changes) == {"Basic", "Pro"}
    amount, basis = changes["Basic"], changes["Pro"]
    assert (amount["plan"], amount["kind"], amount["annual"]) == ("Basic", "amount-changed", False)
    assert (amount["before_year"], amount["after_year"], amount["year_delta"]) == ("12000", "13200", "1200")
    assert (amount["before_currency"], amount["after_currency"]) == ("USD", "USD")
    assert amount["before_per_seat"] is amount["after_per_seat"] is False
    assert (basis["kind"], basis.get("before_year"), basis.get("after_year")) == ("basis-changed", None, None)
    assert (basis["before_currency"], basis["after_currency"]) == ("USD", "EUR")
    assert "year_delta" not in basis
    unsafe = json.loads(run("compare-quotes", "Basic $10/月；Basic $11/月", "Basic $12/月"))
    assert len(unsafe["before_issues"]) == 1 and unsafe["changes"] == []
    assert run("compare-quotes", "Basic $10/月", success=False) == ""
    compact = json.loads(run(
        "compare-quotes", "Basic $10/月按月、$8/月按年；Standard $30/$24",
        "Basic $10/月按月、$8/月按年；Standard $30/$25"))
    parsed = compact["changes"][0]
    assert len(compact["changes"]) == 1 and parsed["annual"] and parsed["year_delta"] == "1200"
    assert (parsed["before_source"], parsed["after_source"]) == ("Standard $30/$24", "Standard $30/$25")
    pasted = json.loads(run(
        "compare-quotes", "Basic $10/月按月、$8/月按年；\r\n\r\nStandard $30/$24",
        "Basic $10/月按月、$8/月按年\nStandard $30/$25"))
    assert pasted == compact
    invalid_line = json.loads(run("compare-quotes", "Basic $10/月；；Basic $96/年\n", "Basic $11/月"))
    assert invalid_line["before_issues"] and invalid_line["changes"] == []
    print("PASS quote comparisons with clipboard line breaks, matched billing and source fragments")
    demand = "2,2,2,2,2,2,8,8,8,8,8,8"
    quote = "Pro $10/用户/月；Pro $96/用户/年"
    seats = json.loads(run("seat-plan", "Pro", demand, quote))
    assert seats["currency"] == "USD" and seats["annual_seats"] == 2
    assert seats["monthly_seats"] == [0] * 6 + [6] * 6
    assert (seats["monthly_only"], seats["annual_only"], seats["best_total"]) == ("60000", "76800", "55200")
    assert run("seat-plan", "Pro", "1,2", quote, success=False) == ""
    assert run("seat-plan", "Pro", demand, "Pro $10/月；Pro $96/年", success=False) == ""
    print("PASS seat cost plan finds the minimum exact cost across annual reservation breakpoints")
    low, high = (",".join([str(n)] * 12) for n in (2, 8))
    robust = json.loads(run("seat-risk", "Pro", low, high, quote))
    assert robust["currency"] == "USD" and robust["annual_seats"] == 3 and robust["worst_regret"] == "12000"
    assert [(item["cost"], item["known_demand_optimum"], item["regret"]) for item in robust["scenarios"]] == [
        ("28800", "19200", "9600"), ("88800", "76800", "12000")]
    assert run("seat-risk", "Pro", low, "2,8", quote, success=False) == ""
    assert robust["annual_commitment"] == "28800"
    # Enumerate every feasible reserve rather than reusing the solver's search.
    costs = [[reserve * 9600 + 12000 * max(demand - reserve, 0)
              for reserve in range(9)] for demand in (2, 8)]
    optima = [min(row) for row in costs]
    for budget in (0, 9599, 9600, 19200, 25000, 28800, 76800, 9223372036854775807):
        expected_regret, expected_reserve = min(
            (max(row[reserve] - optimum for row, optimum in zip(costs, optima)), reserve)
            for reserve in range(min(8, budget // 9600) + 1)
        )
        limited = json.loads(run("seat-risk", "Pro", low, high, quote, str(budget)))
        assert limited["annual_seats"] == expected_reserve
        assert limited["annual_commitment"] == str(expected_reserve * 9600)
        assert limited["worst_regret"] == str(expected_regret)
    assert run("seat-risk", "Pro", low, high, quote, "-1", success=False) == ""
    print("PASS robust seat planning matches enumeration at eight upfront budget limits")
    for budget in (38399, 38400, 76800):
        for cap in (0, 4, 8):
            feasible = [reserve for reserve in range(9)
                        if reserve * 9600 <= budget and max(8 - reserve, 0) <= cap]
            args = ("seat-risk", "Pro", low, high, quote, str(budget), "--monthly-cap", str(cap))
            if not feasible:
                assert run(*args, success=False) == ""
                continue
            expected_regret, expected_reserve = min(
                (max(row[reserve] - optimum for row, optimum in zip(costs, optima)), reserve)
                for reserve in feasible
            )
            limited = json.loads(run(*args))
            assert limited["annual_seats"] == expected_reserve
            assert int(limited["worst_regret"]) == expected_regret
            assert [x["peak_monthly_seats"] for x in limited["scenarios"]] == [
                max(2 - expected_reserve, 0), max(8 - expected_reserve, 0)]
    cap_only = json.loads(run("seat-risk", "Pro", low, high, quote, "--monthly-cap", "4"))
    assert cap_only["annual_seats"] == 4
    assert run("seat-risk", "Pro", low, high, quote, "--monthly-cap", "-1", success=False) == ""
    print("PASS combined cash and capacity limits match exhaustive search at nine constraint pairs")
    tie_quote = TIE_QUOTE
    seven = ",".join(["7"] * 12)
    for budget, cap in ((42000, 7), (29999, 7), (42000, 2), (24000, 3)):
        # Enumerate all feasible integer seats and compare the entire set of minimizers.
        seats = range(max(7 - cap, 0), min(7, budget // 6000) + 1)
        regrets = {i: max(max(i - 2, 0), max(7 - i, 0)) * 6000 for i in seats}
        best = min(regrets.values())
        winners = [i for i in seats if regrets[i] == best]
        result = json.loads(run("seat-risk", "Pro", low, seven, tie_quote,
                                str(budget), "--monthly-cap", str(cap)))
        assert list(range(result["annual_seats"], result["max_optimal_annual_seats"] + 1)) == winners
        assert int(result["worst_regret"]) == best
    print("PASS plateau endpoints and budget-clipped ties match every feasible integer")
    for budget, cap, limit in ((42000, 7, 24000), (29999, 7, 24000), (42000, 2, 24000),
                               (42000, 7, 18000), (42000, 7, 17999), (42000, 7, 42000)):
        valid = [i for i in range(8) if i * 6000 <= budget and 7 - i <= cap
                 and max(max(i - 2, 0), 7 - i) * 6000 <= limit]
        checked = json.loads(run("seat-risk", "Pro", low, seven, tie_quote,
                                 str(budget), "--monthly-cap", str(cap), "--regret-limit", str(limit)))
        assert int(checked["allowance"]["limit"]) == limit
        interval = checked["allowance"].get("feasible_seats")
        assert interval == (dict(minimum=valid[0], maximum=valid[-1]) if valid else None)
    assert run("seat-risk", "Pro", low, seven, tie_quote, "--regret-limit", "-1", success=False) == ""
    print("PASS regret limit feasibility and both endpoints match six exhaustive integer cases")
    mixed = ([1, 7, 0] * 4, [6, 2, 5] * 4)
    for weights, limit, budget, demands in [
        ((1, 3), 24000, 42000, ([2] * 12, [7] * 12)),
        ((3, 1), 24000, 42000, ([2] * 12, [7] * 12)),
        ((1, 1), 24000, 42000, ([2] * 12, [7] * 12)),
        ((1, 3), 24000, 29999, ([2] * 12, [7] * 12)),
        ((1, 3), 17999, 42000, ([2] * 12, [7] * 12)),
        ((1, 255), 42000, 42000, ([2] * 12, [7] * 12)),
        ((2, 5), 16000, 42000, mixed),
        ((5, 2), 38000, 42000, mixed),
    ]:
        all_costs = [[seats * 6000 + 1000 * sum(max(d - seats, 0) for d in demand)
                      for seats in range(max(map(max, demands)) + 1)] for demand in demands]
        choices = []
        for seats, costs in enumerate(zip(*all_costs)):
            worst = max(cost - min(route) for cost, route in zip(costs, all_costs))
            if seats * 6000 <= budget and worst <= limit:
                choices.append((sum(w * c for w, c in zip(weights, costs)), worst, seats))
        inputs = [",".join(map(str, demand)) for demand in demands]
        value = json.loads(run("seat-risk", "Pro", *inputs, tie_quote, str(budget),
                               "--regret-limit", str(limit), "--scenario-weights", ",".join(map(str, weights))))
        result = value.get("weighted_plan")
        if choices:
            cost, worst, seats = min(choices)
            assert (int(result["cost_numerator"]), result["annual_seats"], int(result["worst_regret"])) == (cost, seats, worst)
            assert result["weight_total"] == sum(weights)
            efficient = [
                n for c, r, n in choices
                if not any(c2 <= c and r2 <= r and (c2 < c or r2 < r) for c2, r2, _ in choices)
            ]
            lo, hi = (result["pareto_seats"][k] for k in ("minimum", "maximum"))
            assert list(range(lo, hi + 1)) == efficient
        else:
            assert result is None
    assert run("seat-risk", "Pro", low, seven, tie_quote, "--scenario-weights", "1,256", success=False) == ""
    print("PASS weighted optimum and both dominance objectives match eight exhaustive integer cases")
    for weights, tail, limit, budget, cap, demands in [
        *(([1, 3], tail, 24000, 42000, 7, ([2] * 12, [7] * 12)) for tail in (1, 2, 3, 4)),
        ([1, 3], 2, 17999, 42000, 7, ([2] * 12, [7] * 12)),
        ([2, 5], 4, 38000, 42000, 7, mixed),
        ([1, 3], 3, 24000, 30000, 2, ([2] * 12, [7] * 12)),
        ([1, 3], 3, 24000, 24000, 2, ([2] * 12, [7] * 12)),
    ]:
        costs = [[6000 * reserve + 1000 * sum(max(d - reserve, 0) for d in demand)
                  for reserve in range(max(map(max, demands)) + 1)] for demand in demands]
        candidates, robust_candidates = [], []
        stress_weights = weights[::-1]
        for reserve, totals in enumerate(zip(*costs)):
            regrets = [total - min(route) for total, route in zip(totals, costs)]
            worst = max(regrets)
            if worst <= limit and reserve * 6000 <= budget and max(map(max, demands)) - reserve <= cap:
                weighted_units = sorted((-regret, index) for index, (regret, weight)
                                        in enumerate(zip(regrets, weights)) for _ in range(weight))[:tail]
                baseline_sum = -sum(loss for loss, _ in weighted_units)
                candidates.append((baseline_sum, reserve, worst, weighted_units))
                stress_units = sorted((regret for regret, weight in zip(regrets, stress_weights)
                                       for _ in range(weight)), reverse=True)
                stress_sum = sum(stress_units[:tail])
                robust_candidates.append((max(baseline_sum, stress_sum), reserve, baseline_sum, stress_sum))
        inputs = [",".join(map(str, demand)) for demand in demands]
        command = ("seat-risk", "Pro", *inputs, tie_quote, str(budget), "--monthly-cap", str(cap),
                   "--regret-limit", str(limit), "--scenario-weights", ",".join(map(str, weights)),
                   "--tail-weight", str(tail))
        result = run(*command, success=budget // 6000 >= max(map(max, demands)) - cap)
        if not result:
            assert not candidates and not robust_candidates
            continue
        decision = json.loads(result)
        plan = decision.get("tail_plan")
        if candidates:
            numerator, reserve, worst, units = min(candidates)
            assert (int(plan["regret_numerator"]), plan["annual_seats"], int(plan["worst_regret"])) == (numerator, reserve, worst)
            tied = [seats for amount, seats, _, _ in candidates if amount == numerator]
            assert plan["optimal_seats"] == dict(minimum=min(tied), maximum=max(tied))
            expanded = [(-int(line["regret"]), line["scenario_index"])
                        for line in plan["contributions"] for _ in range(line["used_weight"])]
            assert plan["weight"] == tail and expanded == units
        else:
            assert plan is None
        stressed = json.loads(run(*command, "--stress-weights", ",".join(map(str, stress_weights))))
        robust = stressed.get("stress_tail_plan")
        if robust_candidates:
            worst_tail, reserve, baseline_sum, stress_sum = min(robust_candidates)
            tied = [seats for amount, seats, _, _ in robust_candidates if amount == worst_tail]
            assert robust["annual_seats"] == reserve and robust["weight"] == tail
            assert robust["optimal_seats"] == dict(minimum=min(tied), maximum=max(tied))
            assert (int(robust["baseline_numerator"]), int(robust["stress_numerator"])) == (baseline_sum, stress_sum)
        else:
            assert robust is None
    for flags in (("--stress-weights", "3,1"), ("--tail-weight", "3", "--stress-weights", "1,1"),
                  ("--tail-weight", "3", "--stress-weights", "0,4"), ("--tail-weight", "3", "--stress-weights", "4")):
        assert run("seat-risk", "Pro", low, seven, tie_quote, "--scenario-weights", "1,3", *flags, success=False) == ""
    print("PASS stress tails and tied reserves against independent exhaustive weight profiles")
    assert run("seat-risk", "Pro", low, seven, tie_quote, "--tail-weight", "2", success=False) == ""
    print("PASS eight weighted tails, tied intervals and scenario attribution against exhaustive seats")
    verify_cli_scenario_order(tie_quote)
    queue = run("recheck-queue", "2026-11-20")
    assert len([line for line in queue.splitlines() if line.startswith("APV-")]) == 20
    for args in (("unknown-review-command",), ("trajectory",), ("trajectory", "missing"),
                 ("classes",), ("classes-quote",), ("classes-quote", " "),
                 ("recheck-queue", "2026-02-30"),
                 ("trajectory-summary", "unexpected")):
        run(*args, success=False)
    print("PASS measured trajectories, 1076 category counts, four plan classes, R1 evidence gap and top20 queue")


def verify_recheck_agenda():
    tools = json.loads((ROOT / "data/pricing.json").read_bytes())["tools"]
    start, end = date(2026, 11, 30), date(2026, 12, 8)
    archives, due, gaps = [], [], []
    for tool in tools:
        seen = set()
        archived = False
        consecutive_misses = 0
        for event in sorted(tool["history"], key=lambda item: item["date"]):
            if date.fromisoformat(event["date"]) > start:
                continue
            session = event["session"].strip()
            if not session or session in seen:
                continue
            seen.add(session)
            if event["change"] == "下架":
                archived = True
                consecutive_misses = 0
            elif event["change"] == "未看到价":
                consecutive_misses += 1
            else:
                price = event["new_price"]
                if re.search(r"[0-9]", price) and re.search(
                    r"[$¥€£₹]|\b(?:USD|JPY|CNY|EUR|GBP|CAD|AUD|SAR|INR|kr|AC)\b|[0-9]\s*%",
                    price,
                ):
                    archived = False
                    consecutive_misses = 0
        verified = date.fromisoformat(tool["verified_at"])
        if archived:
            archives.append(tool)
        elif verified > start or verified + timedelta(days=30) <= end:
            due.append((None if verified > start else verified + timedelta(days=30), tool))
        elif tool["reachable"] == "能打开" and tool["pricing_url"]:
            if consecutive_misses >= 2:
                gaps.append({**tool, "status": "unverified"})
            elif tool["status"] != "verified":
                gaps.append(tool)
    due.sort(key=lambda row: (row[0] or date.min, row[1]["key"]))
    gaps.sort(key=lambda tool: (tool["status"] != "partial", tool["key"]))
    for capacity in (20, 22):
        agenda = json.loads(run("recheck-agenda", str(start), str(end), str(capacity), "--include-gaps"))
        ordered = due + [(None, tool) for tool in gaps]
        chosen = ordered[:(end - start).days * capacity + capacity]
        expected = []
        late = 0
        for i, (deadline, tool) in enumerate(chosen):
            planned = start + timedelta(days=i // capacity)
            expected.append(dict(key=tool["key"], name=tool["name"], pricing_url=tool["pricing_url"],
                                 scheduled_on=str(planned),
                                 reason=("evidence-gap" if i >= len(due) else
                                         "manual-evidence" if deadline is None else "review-due")))
            if deadline:
                expected[-1]["review_by"] = str(deadline)
                late += planned > deadline
        assert agenda["assignments"] == expected
        assert agenda["late_count"] == late
        assert (agenda["due_count"], agenda["gap_count"], agenda["archive_count"], agenda["deferred_count"]) == (
            len(due), len(gaps), len(archives), len(ordered) - len(chosen))
    assert run("recheck-agenda", str(end), str(start), "20", success=False) == ""
    assert run("recheck-agenda", str(start), str(end), "0", success=False) == ""
    print("PASS complete pricing ledger agenda against a separate date and capacity calculation")


def verify_cli_scenario_order(quote):
    demands = [[2] * 12, [8] * 12, [2] * 5 + [11] * 7, [9, 0] * 5 + [0, 0]]
    encode = lambda values: ",".join(map(str, values))
    baseline, stress = [4, 2, 1, 5], [1, 3, 5, 3]
    command = ("seat-risk", "Pro", encode(demands[0]), encode(demands[1]), quote)
    options = ("--scenario", encode(demands[2]), "--scenario", encode(demands[3]),
               "--monthly-cap", "8", "--scenario-weights", encode(baseline),
               "--tail-weight", "5", "--stress-weights", encode(stress))
    result = json.loads(run(*command, "48000", *options))
    costs = [[6000 * reserve + 1000 * sum(max(0, d - reserve) for d in case)
              for reserve in range(12)] for case in demands]
    optima = list(map(min, costs))
    by_reserve = {reserve: [row[reserve] - ideal for row, ideal in zip(costs, optima, strict=True)]
                  for reserve in range(3, 9)}
    expected = min(by_reserve, key=lambda reserve: (max(by_reserve[reserve]), reserve))
    assert result["annual_seats"] == expected
    assert by_reserve[expected][2] != by_reserve[expected][3]
    assert [int(row["regret"]) for row in result["scenarios"]] == by_reserve[expected]

    def tail_total(regrets, weights):
        units = [regret for regret, weight in zip(regrets, weights, strict=True) for _ in range(weight)]
        return sum(sorted(units, reverse=True)[:5])

    worst, reserve = min((max(tail_total(regrets, baseline), tail_total(regrets, stress)), r)
                         for r, regrets in by_reserve.items())
    robust = result["stress_tail_plan"]
    assert robust["annual_seats"] == reserve
    assert max(int(robust[key]) for key in ("baseline_numerator", "stress_numerator")) == worst
    order = [2, 0, 3, 1]
    shuffled = json.loads(run("seat-risk", "Pro", *(encode(demands[i]) for i in order[:2]),
                              quote, "48000", "--scenario", encode(demands[order[2]]),
                              "--scenario", encode(demands[order[3]]), "--monthly-cap", "8",
                              "--scenario-weights", encode([baseline[i] for i in order]),
                              "--tail-weight", "5", "--stress-weights", encode([stress[i] for i in order])))
    assert shuffled["scenarios"] == [result["scenarios"][i] for i in order]
    for key in ("annual_seats", "worst_regret", "weighted_plan", "stress_tail_plan"):
        assert shuffled[key] == result[key], key
    extra = ("--scenario", encode(demands[2]))
    assert len(json.loads(run(*command, *(extra * 14)))["scenarios"]) == 16
    assert run(*command, *(extra * 15), success=False) == ""
    assert run(*command, "--scenario", "1,2", success=False) == ""
    tight = json.loads(run(*command, "24000", *options))
    tight_worst, tight_reserve = min((max(by_reserve[r]), r) for r in (3, 4))
    assert (tight["annual_seats"], int(tight["worst_regret"])) == (tight_reserve, tight_worst)
    assert [int(row["regret"]) for row in tight["scenarios"]] == by_reserve[tight_reserve]
    tight_stress = tight["stress_tail_plan"]
    tight_tail, tail_reserve = min(
        (max(tail_total(by_reserve[r], baseline), tail_total(by_reserve[r], stress)), r)
        for r in (3, 4))
    assert tight_stress["annual_seats"] == tail_reserve
    assert max(int(tight_stress[key]) for key in ("baseline_numerator", "stress_numerator")) == tight_tail
    print(f"PASS 4-scenario CLI: {expected} annual seats, worst regret {max(by_reserve[expected])} cents; "
          "weights, scenario permutation, exhaustive reserves and bounds 16/17 verified")
    print("\n相同需求与月付补位上限 8 席")
    print("年付预算 | 年付预留 | 最坏额外成本 | 压力尾部方案预留")
    for budget, plan in ((480, result), (240, tight)):
        regret = int(plan["worst_regret"])
        print(f"USD {budget}.00 | {plan['annual_seats']} 席 | "
              f"USD {regret // 100}.{regret % 100:02d} | {plan['stress_tail_plan']['annual_seats']} 席")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--seat-risk", action="store_true", help="run only the four-scenario seat budget replay")
    args = parser.parse_args()
    if not __debug__:
        parser.error("enable Python assertions (remove -O or PYTHONOPTIMIZE)")
    if args.seat_risk:
        verify_cli_scenario_order(TIE_QUOTE)
    else:
        main()
