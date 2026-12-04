#!/usr/bin/env python3
"""脚本的单元测试（Python 标准库 unittest）。

跑法（项目根目录）：
    python3 -m unittest discover -s tests_py -v

只测纯函数与确定性输出，不联网、不写仓库文件。
"""

import io
import json
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))

import csv_to_json  # noqa: E402
import generate_data  # noqa: E402
import generate_tests  # noqa: E402
import merge_batches  # noqa: E402


class TestMbtEmit(unittest.TestCase):
    def test_mbt_str_escapes(self):
        self.assertEqual(generate_data.mbt_str('a"b'), '"a\\"b"')
        self.assertEqual(generate_data.mbt_str("a\\b"), '"a\\\\b"')
        self.assertEqual(generate_data.mbt_str("a\nb"), '"a\\nb"')
        self.assertEqual(generate_data.mbt_str("a\tb"), '"a\\tb"')
        self.assertEqual(generate_data.mbt_str("中文"), '"中文"')

    def test_status_map_covers_all(self):
        self.assertEqual(
            set(generate_data.STATUS_MAP),
            {"verified", "partial", "unverified"},
        )

    def test_unknown_status_raises(self):
        with self.assertRaises(ValueError):
            generate_data.emit_tool({"status": "bogus", "name": "x"})


class TestGenerateData(unittest.TestCase):
    def test_deterministic(self):
        # 同一份 JSON 生成两次，字节一致
        buf1 = io.StringIO()
        buf2 = io.StringIO()
        with redirect_stdout(buf1):
            generate_data.main()
        first = (ROOT / "pricing_data.mbt").read_text(encoding="utf-8")
        with redirect_stdout(buf2):
            generate_data.main()
        second = (ROOT / "pricing_data.mbt").read_text(encoding="utf-8")
        self.assertEqual(first, second)
        data = json.loads((ROOT / "data" / "pricing.json").read_text(encoding="utf-8"))
        self.assertIn(f"{len(data['tools'])} 个工具", buf1.getvalue())

    def test_generated_file_has_all_tools(self):
        text = (ROOT / "pricing_data.mbt").read_text(encoding="utf-8")
        data = json.loads((ROOT / "data" / "pricing.json").read_text(encoding="utf-8"))
        for tool in data["tools"]:
            self.assertIn(tool["name"], text)


class TestCsvImport(unittest.TestCase):
    def test_seed_import_never_overwrites_the_existing_ledger(self):
        with TemporaryDirectory() as scratch:
            path = Path(scratch) / "pricing.json"
            original = '{"tools": [{"name": "existing full ledger"}]}'
            path.write_text(original, encoding="utf-8")
            with patch.object(csv_to_json, "JSON_PATH", path), patch.object(sys, "argv", ["csv_to_json.py"]):
                self.assertEqual(csv_to_json.main(), 2)
            self.assertEqual(path.read_text(encoding="utf-8"), original)

    def test_parse_rows_count(self):
        rows = csv_to_json.parse_rows(csv_to_json.CSV_PATH)
        self.assertEqual(len(rows), 20)

    def test_thousand_separator_prices_survive(self):
        # CSV 里 ChatGPT/Gemini 的千分位价格没加引号，解析不能切断它们
        rows = {r["name"]: r for r in csv_to_json.parse_rows(csv_to_json.CSV_PATH)}
        self.assertIn("1,400", rows["ChatGPT / OpenAI"]["paid_raw"])
        self.assertIn("16,800", rows["ChatGPT / OpenAI"]["paid_raw"])
        self.assertIn("1,450", rows["Gemini / Google"]["paid_raw"])
        self.assertIn("2,900", rows["Gemini / Google"]["paid_raw"])
        self.assertEqual(
            rows["ChatGPT / OpenAI"]["student"], "定价页未见通用学生折扣；ChatGPT for Teachers 美国K-12教师免费至2027年6月，另有Edu版面向高校"
        )

    def test_billing_reassembly(self):
        rows = {r["name"]: r for r in csv_to_json.parse_rows(csv_to_json.CSV_PATH)}
        self.assertEqual(rows["DeepSeek"]["billing_csv"], "按量，无月/年订阅")
        self.assertEqual(rows["Gemini / Google"]["billing_csv"], "按月，年付最高省16%")
        self.assertEqual(rows["Claude / Anthropic"]["billing_csv"], "月/年均有")
        self.assertEqual(rows["Qwen / 通义千问"]["billing_csv"], "—")

    def test_json_invariants(self):
        # 不变量断言：不写死总数/分档数，数据扩到 200、1000 条也不用改。
        data = json.loads((ROOT / "data" / "pricing.json").read_text(encoding="utf-8"))
        tools = data["tools"]
        self.assertGreater(len(tools), 0)
        from collections import Counter

        # 状态只在三档里；货币只在 11 种口径 + 空里（R4 起含 EUR/GBP/CAD/AUD/
        # SAR/INR/kr/AC）；可达性只在三种里
        self.assertTrue(
            set(t["status"] for t in tools)
            <= {"verified", "partial", "unverified"}
        )
        self.assertTrue(
            set(t["currency"] for t in tools)
            <= {"USD", "JPY", "CNY", "EUR", "GBP", "CAD", "AUD", "SAR", "INR", "kr", "AC", ""}
        )
        self.assertTrue(
            set(t["reachable"] for t in tools) <= {"能打开", "打不开", "受限"}
        )
        # 记录键唯一且非空；核验会话非空；三档都有记录
        keys = [t["key"] for t in tools]
        self.assertEqual(len(keys), len(set(keys)))
        self.assertTrue(all(k for k in keys))
        self.assertTrue(all(t["session"] for t in tools))
        self.assertTrue(set(t["status"] for t in tools) == {"verified", "partial", "unverified"})
        # 未核验到的行 paid_price 必须为空，货币、计费也为空
        for t in tools:
            if t["status"] == "unverified":
                self.assertEqual(t["paid_price"], "")
                self.assertEqual(t["currency"], "")
                self.assertEqual(t["billing"], "")
            # 涨价/降价的 history 必须新旧价俱全且不同
            for h in t.get("history", []):
                self.assertIn(
                    h["change"],
                    {"无变化", "涨价", "降价", "下架", "新档位", "未看到价"},
                )
                if h["change"] in ("涨价", "降价"):
                    self.assertTrue(h["old_price"])
                    self.assertTrue(h["new_price"])
                    self.assertNotEqual(h["old_price"], h["new_price"])


class TestGenerateTests(unittest.TestCase):
    def test_deterministic(self):
        buf = io.StringIO()
        with redirect_stdout(buf):
            generate_tests.main()
        first = (ROOT / "pricing_generated_test.mbt").read_text(encoding="utf-8")
        with redirect_stdout(io.StringIO()):
            generate_tests.main()
        second = (ROOT / "pricing_generated_test.mbt").read_text(encoding="utf-8")
        self.assertEqual(first, second)
        data = json.loads((ROOT / "data" / "pricing.json").read_text(encoding="utf-8"))
        self.assertIn(f"{len(data['tools'])} 条测试", buf.getvalue())

    def test_generator_escapes_test_names_containing_quotes(self):
        with TemporaryDirectory() as scratch:
            source_path = Path(scratch) / "one.json"
            target = Path(scratch) / "generated.mbt"
            tool = dict(name='Quoted "Pro"', currency="USD", status="verified",
                        billing="按月", verified_at="2026-11-15", reachable="能打开",
                        key="APV-1234", session="one")
            source_path.write_text(json.dumps({"tools": [tool]}), encoding="utf-8")
            with (
                patch.object(generate_tests, "JSON_PATH", source_path),
                patch.object(generate_tests, "OUT_PATH", target),
                redirect_stdout(io.StringIO()),
            ):
                self.assertEqual(generate_tests.main(), 0)
            self.assertIn(
                r'test "generated: Quoted \"Pro\" status" {',
                target.read_text(encoding="utf-8"),
            )

    def test_billing_category_matches_moonbit(self):
        self.assertEqual(generate_tests.billing_category("按量，无月/年订阅"), "按量")
        self.assertEqual(generate_tests.billing_category("按月，年付最高省16%"), "按月")
        self.assertEqual(generate_tests.billing_category("月/年均有"), "月/年")
        self.assertEqual(generate_tests.billing_category(""), "")


class TestMirrorValidate(unittest.TestCase):
    """镜像校验与 MoonBit validate.mbt 同步：纯费率价例外（Patreon 10%）。"""

    def _tool(self, **over):
        t = {
            "key": "APV-9999",
            "session": "20261115-T",
            "name": "测试工具",
            "pricing_url": "https://example.com/pricing",
            "free_tier": "Free $0",
            "paid_price": "Plus $8/月",
            "currency": "USD",
            "billing": "按月",
            "student_discount": "未见",
            "reachable": "能打开",
            "verified_at": "2026-11-15",
            "status": "verified",
            "note": "test fixture",
            "history": [],
        }
        t.update(over)
        return t

    def test_rate_only_price_ok(self):
        t = self._tool(
            name="Patreon",
            status="partial",
            paid_price="平台费为收入的 10%（另加支付处理等费用），无固定月费",
            currency="USD",
            billing="其他",
        )
        self.assertEqual(merge_batches.mirror_validate([t]), [])

    def test_usd_price_without_dollar_still_issue(self):
        t = self._tool(paid_price="Plus 8/月")
        issues = merge_batches.mirror_validate([t])
        self.assertEqual(len(issues), 1)
        self.assertIn("没有 $", issues[0])

    def test_eur_price_with_euro_sign_ok(self):
        t = self._tool(paid_price="Plus €8/月", currency="EUR")
        self.assertEqual(merge_batches.mirror_validate([t]), [])

    def test_eur_price_without_euro_sign_is_issue(self):
        t = self._tool(paid_price="Plus 8/月", currency="EUR")
        issues = merge_batches.mirror_validate([t])
        self.assertEqual(len(issues), 1)
        self.assertIn("没有 €", issues[0])


    def _apply(self, handler, tag, tool, **observation):
        row = {"key": tool["key"], "name": tool["name"], **observation}
        with TemporaryDirectory() as scratch:
            path = Path(scratch) / "recheck.json"
            path.write_text(json.dumps({"results": [row]}), encoding="utf-8")
            with patch.object(merge_batches, f"RECHECK{tag}_FILES", [path]), redirect_stdout(io.StringIO()):
                return handler([tool])

    def test_late_import_preserves_current_fee_and_historical_original_price(self):
        t = self._tool(paid_price="$30/月", verified_at="2026-11-30")
        batch = dict(change="涨价", old_price="$10/月", new_price="$12/月", bump=True)
        self.assertEqual(self._apply(merge_batches.apply_recheck4, 4, t, **batch), 1)
        self.assertEqual((t["paid_price"], t["verified_at"]), ("$30/月", "2026-11-30"))
        self.assertEqual(t["history"][0]["old_price"], "$10/月")
        self.assertEqual(t["history"][0]["new_price"], "$12/月")
        self.assertEqual(self._apply(merge_batches.apply_recheck4, 4, t, **batch), 0)

    def test_recheck_rejects_empty_and_truncated_identity(self):
        for reported_name in ("", "Pro Ser"):
            with self.subTest(reported_name=reported_name):
                tool = self._tool(name="Pro Service", paid_price="$10/月")
                self.assertEqual(self._apply(
                    merge_batches.apply_recheck4, 4, tool, name=reported_name,
                    change="涨价", old_price="$10/月", new_price="$12/月", bump=True,
                ), 0)
                self.assertEqual((tool["paid_price"], tool["history"]), ("$10/月", []))
        known_alias = self._tool(key="APV-0884", name="Táve (现 VSCO Workspace)")
        self.assertEqual(self._apply(
            merge_batches.apply_recheck4, 4, known_alias, name="Táve", change="无变化",
        ), 1)

    def test_missed_capture_cannot_extend_verified_date(self):
        t = self._tool(verified_at="2026-11-08")
        self.assertEqual(self._apply(
            merge_batches.apply_recheck5, 5, t, change="未看到价", bump=True,
        ), 1)
        self.assertEqual(t["verified_at"], "2026-11-08")
        self.assertEqual(t["history"][0]["change"], "未看到价")

    def test_unverified_new_amount_cannot_inherit_old_verified_status(self):
        for status in ("", "unverified"):
            with self.subTest(status=status):
                tool = self._tool(paid_price="$30/月")
                self.assertEqual(self._apply(
                    merge_batches.apply_recheck4, 4, tool, change="新档位",
                    paid_price="$12/月", status=status, bump=True,
                ), 0)
                self.assertEqual((tool["paid_price"], tool["status"]), ("$30/月", "verified"))
                self.assertEqual(tool["history"], [])

    def test_mirror_does_not_accept_whitespace_identifiers_or_empty_host(self):
        t = self._tool(key="  ", session="　", name="   ", pricing_url="https://")
        self.assertEqual(len(merge_batches.mirror_validate([t])), 4)
        self.assertFalse(merge_batches.valid_date("2026-12-04\n"))
        self.assertFalse(merge_batches.is_rate_only("€ 11/month plus 3%"))
        self.assertFalse(merge_batches.is_rate_only("% discount"))

    def test_generate_and_import_reject_duplicate_json_keys_without_writing(self):
        with TemporaryDirectory() as scratch:
            data = Path(scratch) / "pricing.json"
            output = Path(scratch) / "generated.mbt"
            valid_row = json.dumps(self._tool(), ensure_ascii=False)
            duplicate = valid_row.replace('"paid_price":', '"paid_price": "altered", "paid_price":')
            data.write_text('{"tools": [' + duplicate + ']}', encoding="utf-8")
            for generator in (generate_data, generate_tests):
                with patch.object(generator, "JSON_PATH", data), patch.object(generator, "OUT_PATH", output):
                    with self.assertRaisesRegex(ValueError, "paid_price"):
                        generator.main()
                    self.assertFalse(output.exists())
            original = data.read_bytes()
            with patch.object(merge_batches, "PRICING_JSON", data), patch.object(sys, "argv", ["merge_batches.py"]):
                with self.assertRaisesRegex(ValueError, "paid_price"):
                    merge_batches.main()
            self.assertEqual(data.read_bytes(), original)

    def test_append_uses_highest_existing_key_even_with_an_interior_gap(self):
        rows = [
            self._tool(key="APV-0001", name="One"),
            self._tool(key="APV-0003", name="Three"),
        ]
        with TemporaryDirectory() as scratch:
            path = Path(scratch) / "batch_A.json"
            path.write_text(json.dumps([self._tool(name="New")]), encoding="utf-8")
            with patch.object(merge_batches, "BATCH_DIR", Path(scratch)), redirect_stdout(io.StringIO()):
                self.assertEqual(merge_batches.merge_batches(rows, only="A"), 1)
        self.assertEqual([row["key"] for row in rows], ["APV-0001", "APV-0003", "APV-0004"])

    def test_named_recheck_flag_runs_only_that_recheck(self):
        with TemporaryDirectory() as scratch:
            data = Path(scratch) / "pricing.json"
            data.write_text(json.dumps({"tools": [self._tool()]}), encoding="utf-8")
            with (
                patch.object(merge_batches, "PRICING_JSON", data),
                patch.object(sys, "argv", ["merge_batches.py", "--recheck2-only"]),
                patch.object(merge_batches, "apply_reverify") as r1,
                patch.object(merge_batches, "apply_recheck2", return_value=0) as r2,
                patch.object(merge_batches, "apply_recheck3", return_value=0) as r3,
                patch.object(merge_batches, "apply_recheck4", return_value=0) as r4,
                patch.object(merge_batches, "apply_recheck5", return_value=0) as r5,
                patch.object(merge_batches, "merge_batches") as expand,
                redirect_stdout(io.StringIO()),
            ):
                self.assertEqual(merge_batches.main(), 0)
                r2.assert_called_once()
                for other in (r1, r3, r4, r5, expand):
                    other.assert_not_called()


if __name__ == "__main__":
    unittest.main()
