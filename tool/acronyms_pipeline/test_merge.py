"""Tests for merge.py.  Run: py tool/acronyms_pipeline/test_merge.py"""
import json
import os
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import merge  # noqa: E402

SOURCES = merge.load_sources()
BASE = {'א"א': ["אברהם אבינו", "אשת איש"], 'ב"ד': ["בית דין"], 'ג"ש': ["גזירה שווה"]}


def row(key, exp, status="approved", source="jastrow-sefaria", reviewer="מיכאל", date="2026-10-27", ref="Jastrow, שורה 9"):
    return {"key": key, "expansion": exp, "status": status, "source": source, "reference": ref, "notes": "",
            "reviewer": reviewer, "reviewed_at": date}


class Apply(unittest.TestCase):
    def test_baseline_meanings_are_preserved_even_when_filters_flag_them(self):
        base = {'א"א': ["אברהם אבינו", 'א"א'], 'ט"ו': ["חמישה עשר"]}
        merged, stats = merge.apply(base, [])
        self.assertEqual(merged, base)
        self.assertEqual((stats["removed_meanings"], stats["removed_keys"]), (0, 0))

    def test_removals_drop_pairs_and_empty_keys_but_nothing_else(self):
        base = {'א"א': ["אברהם אבינו", 'א"א'], 'רמ"בם': ["רמבם"], 'ט"ו': ["חמישה עשר"]}
        merged, stats = merge.apply(base, [], removals={('א"א', 'א"א'), ('רמ"בם', "רמבם")})
        self.assertEqual(merged, {'א"א': ["אברהם אבינו"], 'ט"ו': ["חמישה עשר"]})
        self.assertEqual((stats["removed_meanings"], stats["removed_keys"]), (2, 1))

    def test_gematria_suggestions_are_not_removed(self):
        import csv, tempfile
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "r.csv")
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write("\n".join(["key,expansion,reason", 'ט"ו,חמישה עשר,gematria_number',
                                   'רמ"בם,רמבם,same_as_key', ""]))
            self.assertEqual(merge.read_removals(path), {('רמ"בם', "רמבם")})

    def test_shipped_removals_are_gone_from_the_dictionary_and_fail_the_filters(self):
        import filters
        here = os.path.dirname(os.path.abspath(__file__))
        with open(os.path.join(here, "..", "..", "assets", "Acronyms.json"), encoding="utf-8") as f:
            shipped = json.load(f)
        variant_pairs = merge.read_removals(reasons={"number_variant"})
        for key, meaning in merge.read_removals() - variant_pairs:
            self.assertNotIn(meaning, shipped.get(key, []), (key, meaning))
            self.assertTrue(filters.check_expansion(key, meaning)[0], (key, meaning))

        with open(os.path.join(here, "..", "..", "assets", merge.NUMBER_VARIANTS_ASSET), encoding="utf-8") as f:
            variants = json.load(f)
        self.assertEqual({(key, meaning) for key, meanings in variants.items() for meaning in meanings}, variant_pairs)
        for key, meanings in variants.items():
            kept_numbers = {filters.number_meaning(meaning) for meaning in shipped[key]} - {None}
            for meaning in meanings:
                self.assertNotIn(meaning, shipped[key], (key, meaning))
                self.assertIn(filters.number_meaning(meaning), kept_numbers, (key, meaning))

    def test_number_variants_are_removed_but_the_first_spelling_stays(self):
        import csv, tempfile
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "r.csv")
            with open(path, "w", encoding="utf-8", newline="") as f:
                f.write("\n".join(["key,expansion,reason", 'ט"ו,חמישה עשר,gematria_number',
                                   'ט"ו,חמש עשרה,number_variant', ""]))
            removals = merge.read_removals(path)
        self.assertEqual(removals, {('ט"ו', "חמש עשרה")})
        merged, _ = merge.apply({'ט"ו': ["חמישה עשר", "חמש עשרה", "טוב ורע"]}, [], removals=removals)
        self.assertEqual(merged, {'ט"ו': ["חמישה עשר", "טוב ורע"]})

    def test_clean_baseline_lists_only_later_spellings_as_number_variants(self):
        import clean_baseline
        base = {'ט"ו': ["חמישה עשר", "חמש עשרה", "טוב ורע"], 'בכ"ה': ["בעשרים וחמישה", "בעשרים וחמש"],
                'כ"א': ["כל אחד", "כל אחת"]}
        self.assertEqual(clean_baseline.removals(base),
                         [('ט"ו', "חמישה עשר", "gematria_number"), ('ט"ו', "חמש עשרה", "number_variant"),
                          ('בכ"ה', "בעשרים וחמש", "number_variant")])

    def test_shipped_dictionary_has_no_key_that_spells_one_number_twice(self):
        import filters
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "Acronyms.json")
        with open(path, encoding="utf-8") as f:
            shipped = json.load(f)
        self.assertEqual({k: v for k, v in shipped.items() if filters.number_variants(v)}, {})

    def test_agent_rows_enter_only_from_flagged_sources(self):
        agent = dict(status="agent_approved", reviewer="agent:claude-sonnet-5-5")
        rows = [row('א"ח', "אורח חיים", source="stern-ref", **agent),
                row('ב"ח', "בית חדש", source="agent-verified-reference", **agent)]
        sources = {"stern-ref": {"merge_agent_checked": True}, "agent-verified-reference": {}}
        merged, stats = merge.apply(BASE, rows, sources=sources)
        self.assertIn('א"ח', merged)
        self.assertNotIn('ב"ח', merged)
        self.assertEqual((stats["human_approved_rows"], stats["agent_approved_rows"]), (0, 1))
        self.assertNotIn('א"ח', merge.apply(BASE, rows, sources=None)[0])
        self.assertNotIn('א"ח', merge.apply(BASE, rows, human_only=True, sources=sources)[0])

    def test_shipped_flags_are_only_on_sources_that_exist_in_the_ledger(self):
        flagged = {k for k, v in SOURCES.items() if v.get("merge_agent_checked")}
        used = {r["source"] for r in merge.read_ledger() if r["status"] == "agent_approved"}
        self.assertTrue(flagged <= used, flagged - used)
        for k in flagged:
            self.assertEqual(SOURCES[k]["status"], "allowed")

    def test_shipped_dictionary_has_no_multi_word_keys(self):
        # a Stern line like "דע\"ד בל\"ד" is two acronyms; its meaning must never be filed under the first one
        path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "Acronyms.json")
        with open(path, encoding="utf-8") as f:
            self.assertEqual([k for k in json.load(f) if len(k.split()) > 1], [])

    def test_new_meaning_is_appended_and_order_is_kept(self):
        merged, stats = merge.apply(BASE, [row('א"א', "אי אפשר")])
        self.assertEqual(merged['א"א'], ["אברהם אבינו", "אשת איש", "אי אפשר"])
        self.assertEqual(list(merged), list(BASE))
        self.assertEqual(stats["new_meanings"], 1)
        self.assertEqual(stats["new_keys"], 0)

    def test_new_key_goes_to_its_alphabetical_place(self):
        merged, stats = merge.apply(BASE, [row('ב"ה', "בית הלל")])
        self.assertEqual(list(merged), ['א"א', 'ב"ד', 'ב"ה', 'ג"ש'])
        self.assertEqual(stats["new_keys"], 1)

    def test_only_approved_rows_enter(self):
        merged, _ = merge.apply(BASE, [row('ב"ה', "בית הלל", status="pending"), row('ד"ה', "דיבור המתחיל", status="rejected"),
                                       row('ה"ה', "הרי הוא", status="needs_review")])
        self.assertEqual(merged, BASE)

    def test_existing_meaning_is_not_duplicated(self):
        merged, stats = merge.apply(BASE, [row('ב"ד', "בית  דין"), row('בד', "בית דין")])
        self.assertEqual(merged['ב"ד'], ["בית דין"])
        self.assertEqual(stats["already_present"], 2)

    def test_baseline_is_not_modified(self):
        before = json.dumps(BASE, ensure_ascii=False)
        merge.apply(BASE, [row('א"א', "אי אפשר")])
        self.assertEqual(json.dumps(BASE, ensure_ascii=False), before)

    def test_output_is_deterministic(self):
        rows = [row('ב"ה', "בית הלל"), row('א"א', "אי אפשר"), row('ג"ח', "גמילות חסדים")]
        a = merge.dump(merge.apply(BASE, rows)[0])
        b = merge.dump(merge.apply(BASE, list(reversed(rows)))[0])
        self.assertEqual(a, b)

    def test_layout_matches_the_shipped_file(self):
        root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "assets", "Acronyms.json")
        with open(root, "rb") as f:
            raw = f.read()
        self.assertEqual(merge.dump(json.loads(raw.decode("utf-8"))), raw)


class Validate(unittest.TestCase):
    def problems(self, *rows):
        return merge.validate(list(rows), SOURCES)

    def test_good_row(self):
        self.assertEqual(self.problems(row('ב"ה', "בית הלל")), [])

    def test_agent_cannot_approve(self):
        for who in ["agent", "claude", "auto-review", "GPT", "בדיקה אוטומטית", "", "claude_code", "auto_approve", "ChatGPT",
                    "Gemini", "Opus 5", "קלוד", "robot", "review-bot"]:
            self.assertTrue(self.problems(row('ב"ה', "בית הלל", reviewer=who)), who)

    def test_blocked_and_lead_sources_cannot_approve(self):
        self.assertTrue(self.problems(row('ב"ה', "בית הלל", source="jewishbooks")))
        self.assertTrue(self.problems(row('ב"ה', "בית הלל", source="dicta-lead")))
        self.assertTrue(self.problems(row('ב"ה', "בית הלל", source="unknown")))

    def test_real_names_are_fine(self):
        for who in ["מיכאל", "Michael Levi", "י. כהן", "palmoni5", "Maya"]:
            self.assertEqual(self.problems(row('ב"ה', "בית הלל", reviewer=who)), [], who)

    def test_reference_and_date_are_required(self):
        self.assertTrue(self.problems(row('ב"ה', "בית הלל", ref="")))
        self.assertTrue(self.problems(row('ב"ה', "בית הלל", date="")))
        for bad in ["2026-99-99", "2026-99-99xyz", "27/10/2026", "2026-10-27T10:00"]:
            self.assertTrue(self.problems(row('ב"ה', "בית הלל", date=bad)), bad)

    def test_key_must_be_in_dictionary_spelling(self):
        for key in ["abc", 'א"ב"ג', 'a"b', "אב", "", 'א ב"ג']:
            self.assertTrue(self.problems(row(key, "בית הלל")), key)

    def test_expansion_must_be_normalised(self):
        for exp in ["פרק\u200f א", "פרק  א", " פרק א.", "פרק א\u00ad", "פרק \u201cא\u201d", "פרַק א", "פרק־א"]:
            self.assertTrue(self.problems(row('פ"א', exp)), repr(exp))

    def test_noise_cannot_be_approved(self):
        self.assertTrue(self.problems(row('צמיער', "צדיק מם יוד עין ריש")))
        self.assertTrue(self.problems(row('קכ"ג', "מאה עשרים ושלוש")))

    def test_rejected_rows_need_no_reviewer(self):
        self.assertEqual(self.problems(row('ב"ה', "בית הלל", status="rejected", reviewer="", ref="", date="")), [])

    def test_duplicate_decisions(self):
        self.assertTrue(self.problems(row('ב"ה', "בית הלל"), row('ב"ה', "בית הלל", status="rejected")))


class AgentApproved(unittest.TestCase):
    def agent(self, **kw):
        return row('ב"ה', "בית הלל", status="agent_approved", source="agent-verified-reference", reviewer="agent:claude-sonnet-5-5", **kw)

    def test_valid_agent_row_waits_for_human_review(self):
        r = self.agent()
        self.assertEqual(merge.validate([r], SOURCES), [])
        merged, stats = merge.apply(BASE, [r, row('ג"ח', "גמילות חסדים")])
        self.assertNotIn('ב"ה', merged)
        self.assertIn('ג"ח', merged)
        self.assertEqual((stats["agent_approved_rows"], stats["human_approved_rows"]), (0, 1))

    def test_human_only_leaves_agent_rows_out(self):
        merged, _ = merge.apply(BASE, [self.agent()], human_only=True)
        self.assertEqual(merged, BASE)

    def test_agent_row_must_say_it_is_an_agent(self):
        for who in ["מיכאל", "", "claude", "agent:", "agent:x y"]:
            r = self.agent()
            r["reviewer"] = who
            self.assertTrue(merge.validate([r], SOURCES), who)

    def test_agent_row_still_needs_reference_date_and_clean_text(self):
        self.assertTrue(merge.validate([self.agent(ref="")], SOURCES))
        self.assertTrue(merge.validate([self.agent(date="soon")], SOURCES))
        r = self.agent()
        r["key"], r["expansion"] = 'קכ"ג', "מאה עשרים ושלוש"
        self.assertTrue(merge.validate([r], SOURCES))

    def test_a_human_row_cannot_use_an_agent_reviewer_id(self):
        self.assertTrue(merge.validate([row('ב"ה', "בית הלל", reviewer="agent:claude-sonnet-5-5")], SOURCES))


class SearchAsset(unittest.TestCase):
    def test_check_verifies_all_three_assets(self):
        import tempfile

        base = {**BASE, 'י"ד': ["ארבעה עשר", "ארבע עשרה"]}
        variants = {('י"ד', "ארבע עשרה")}

        def read_removals(reasons=merge.REMOVAL_REASONS):
            return variants if reasons == {"number_variant"} else variants | {('א"א', "אשת איש")}

        with tempfile.TemporaryDirectory() as d:
            baseline, target, search, number_variants = [
                os.path.join(d, name) for name in ["base.json", "dictionary.json", "search.json", "variants.json"]
            ]
            with open(baseline, "w", encoding="utf-8") as f:
                json.dump(base, f, ensure_ascii=False)
            args = ["merge.py", "--baseline", baseline, "--target", target, "--search-target", search,
                    "--number-variants-target", number_variants]
            outputs = ["--out", target, "--search-out", search, "--number-variants-out", number_variants]
            with patch.object(merge, "read_ledger", return_value=[row('ב"ה', "בית הלל")]), \
                    patch.object(merge, "read_removals", side_effect=read_removals), \
                    patch("builtins.print"):
                with patch.object(sys, "argv", args + outputs):
                    merge.main()
                with open(search, encoding="utf-8") as f:
                    self.assertEqual(list(json.load(f).items()), list(base.items()))
                with open(target, encoding="utf-8") as f:
                    self.assertEqual(json.load(f), {'א"א': ["אברהם אבינו"], 'ב"ד': ["בית דין"], 'ב"ה': ["בית הלל"],
                                                   'ג"ש': ["גזירה שווה"], 'י"ד': ["ארבעה עשר"]})
                with open(number_variants, encoding="utf-8") as f:
                    self.assertEqual(json.load(f), {'י"ד': ["ארבע עשרה"]})
                with patch.object(sys, "argv", args + ["--check"]), self.assertRaises(SystemExit) as result:
                    merge.main()
                self.assertEqual(result.exception.code, 0)
                for path in [target, search, number_variants]:
                    with open(path, "r+", encoding="utf-8", newline="") as f:
                        contents = f.read()
                        f.seek(0)
                        f.write("{}")
                        f.truncate()
                    with patch.object(sys, "argv", args + ["--check"]), self.assertRaises(SystemExit) as result:
                        merge.main()
                    self.assertEqual(result.exception.code, 1, path)
                    with open(path, "w", encoding="utf-8", newline="") as f:
                        f.write(contents)


class Imports(unittest.TestCase):
    def test_short_csv_row_does_not_crash(self):
        import tempfile

        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "short.csv")
            with open(p, "w", encoding="utf-8", newline="") as f:
                f.write("key,expansion,status,source,reference,notes,reviewer,reviewed_at\n")
                f.write('ב"ה,בית הלל,approved\n')
            rows = merge.read_ledger(p)
        self.assertEqual(rows[0]["reviewer"], "")
        self.assertTrue(merge.validate(rows, SOURCES))

    def test_later_decision_replaces_earlier(self):
        import csv
        import tempfile

        ledger = [row('ב"ה', "בית הלל", status="needs_review")]
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "export.csv")
            with open(p, "w", encoding="utf-8-sig", newline="") as f:  # the review page writes a BOM
                w = csv.DictWriter(f, merge.COLUMNS)
                w.writeheader()
                w.writerow(row('ב"ה', "בית הלל"))
            out = merge.import_exports(ledger, [p])
        self.assertEqual([r["status"] for r in out], ["approved"])


if __name__ == "__main__":
    unittest.main()
