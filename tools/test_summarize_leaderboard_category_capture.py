import json
import re
import struct
import unittest

from summarize_leaderboard_category_capture import (
    DEFAULT_DECODED_IMAGE,
    EXPECTED_TABLE_POINTERS,
    ROOT,
    TEMPLATE_STRIDE,
    load_spec_image,
    match_spec,
    parse_log,
    parse_utc_offset,
    summarize_category,
)


ACCEPTED_LOG = (
    ROOT / "artifacts/leaderboard-provider-formatter-20261121"
    / "device-run-extended-cold-20261121-144158/leaderboard-private.logcat.txt"
)
FILTER_LOG = (
    ROOT / "artifacts/leaderboard-request-trace-expanded-20261121/lb-trace-v4-filter.logcat.txt"
)
IGNITION_LOG = (
    ROOT / "artifacts/leaderboard-category-capture-20261121"
    / "ignition-150248/leaderboard-category.logcat.txt"
)
IGNITION_CLOSED = ROOT / "artifacts/leaderboard-category-capture-20261121/ignition-151503"


def transaction(text, query):
    by_rank = query == "ByRank"
    wrapper = "sub_8214CBE8-entry" if by_rank else "sub_8214CC48-entry"
    lines = text.splitlines()
    start = None
    for index, line in enumerate(lines):
        if "event=sub_824D43C8-entry" in line:
            start = index
        elif start is not None and "event=sub_824D43C8-return" in line:
            candidate = "\n".join(lines[start : index + 1])
            if f"event={wrapper}" in candidate:
                return candidate
    raise AssertionError(f"no {query} transaction in fixture")


def bracket(text, query):
    marker = f"11-21 12:00:00.000 100 100 I HLEIG-LB-CAPTURE: category=TraceRoute query={query}"
    return f"{marker} phase=begin\n{text}\n{marker} phase=end\n"


def begin_only(text, query):
    return bracket(text, query).rsplit("\n", 2)[0] + "\n"


class CategoryCaptureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        for path in (DEFAULT_DECODED_IMAGE, ACCEPTED_LOG, FILTER_LOG):
            if not path.is_file():
                raise unittest.SkipTest(f"local replay fixture unavailable: {path.name}")
        cls.image = load_spec_image(DEFAULT_DECODED_IMAGE)
        cls.rank = transaction(ACCEPTED_LOG.read_text(encoding="utf-8-sig"), "ByRank")
        cls.xuid = transaction(FILTER_LOG.read_text(encoding="utf-8-sig"), "ByXuid")

    def summarize(self, log):
        return summarize_category(log, "TraceRoute", self.image)

    def test_accepted_rank_trace_preserves_candidate_scope(self):
        report = self.summarize(bracket(self.rank, "ByRank"))
        rank = report["queries"]["ByRank"]["requests"][0]
        self.assertEqual(rank["issues"], [])
        self.assertEqual(rank["mapping"]["ui_selector"], 5)
        self.assertEqual(rank["mapping"]["manager_selector"], 0)
        self.assertEqual(rank["mapping"]["template_index"], 0)
        self.assertEqual(rank["mapping"]["spec_address"], "0x820DACE8")
        self.assertEqual(len(bytes.fromhex(rank["mapping"]["spec_bytes_hex"])), 136)
        self.assertEqual(rank["request"]["pivot"], 1)
        self.assertEqual(rank["provider"]["required_bytes"], 8)
        self.assertTrue(rank["candidate_response"])
        self.assertEqual(rank["enumeration"]["scope"], "nonempty_header_and_first_row_observed")
        self.assertEqual(rank["enumeration"]["first_row"]["gamertag"], "Local User")
        self.assertEqual(report["status"], "request_mapping_incomplete")
        self.assertFalse(report["result_payload_fully_verified"])

    def test_original_xuid_trace_proves_guest_pivot_without_provider_shape(self):
        report = self.summarize(bracket(self.xuid, "ByXuid"))
        xuid = report["queries"]["ByXuid"]["requests"][0]
        self.assertEqual(xuid["mapping"]["view_id"], 13)
        self.assertEqual(xuid["request"]["pivot"], "B13EBABEBABEBABE")
        self.assertEqual(xuid["request"]["ui_filter"], 1)
        self.assertIn("local provider create and size pair missing", xuid["issues"])
        self.assertEqual(xuid["enumeration"]["scope"], "unobserved")
        self.assertIsNone(report["mapping"])

    def synthetic_complete_log(self):
        # Provide a deterministic parser fixture for the SDK events absent from the historical
        # ByXuid capture. These records exist only in memory and are never saved as device evidence.
        pid, tid = parse_log(self.rank)[0].pid, parse_log(self.rank)[0].tid
        xuid = re.sub(
            r"(?m)^(\S+)\s+\d+\s+\d+\s+I ",
            rf"\1 {pid} {tid} I ",
            self.xuid,
        )
        lines = xuid.splitlines()
        position = next(i for i, line in enumerate(lines) if "event=sub_8214CC48-return" in line)
        prefix = f"11-21 12:00:00.001 {pid} {tid} I HLEIG-LB-PROVIDER:"
        lines[position:position] = [
            f"{prefix} event=create by_rank=0 pivot=B13EBABEBABEBABE rows=10 store=1",
            f"{prefix} event=size by_rank=0 view=13 requested_columns=0 required=8",
        ]
        return bracket(self.rank, "ByRank") + bracket("\n".join(lines), "ByXuid")

    def test_complete_mapping_keeps_wire_and_result_verdicts_unverified(self):
        report = self.summarize(self.synthetic_complete_log())
        self.assertEqual(report["issues"], [])
        self.assertEqual(report["status"], "request_mapping_verified")
        self.assertEqual(report["mapping"]["view_id"], 13)
        self.assertEqual(report["mapping"]["requested_columns"], [])
        self.assertFalse(report["wire_valid"])
        self.assertFalse(report["production_semantics_verified"])
        self.assertFalse(report["result_payload_fully_verified"])

    def test_other_thread_provider_events_cannot_complete_mapping(self):
        sample = self.synthetic_complete_log()
        separated = re.sub(
            r"(?m)^(\S+ \S+ \d+) \d+( I HLEIG-LB-PROVIDER: event=create by_rank=0 )",
            r"\1 99999\2",
            sample,
        )
        report = self.summarize(separated)
        self.assertIsNone(report["mapping"])
        self.assertTrue(any("provider create and size pair missing" in issue for issue in report["issues"]))

    def test_requests_from_two_processes_do_not_complete_mapping(self):
        rank_and_xuid = self.synthetic_complete_log()
        rank, marker, xuid = rank_and_xuid.partition("query=ByXuid phase=begin")
        old_pid = parse_log(self.rank)[0].pid
        xuid = re.sub(rf" {old_pid} (?=\d+ I )", " 98765 ", xuid)
        report = self.summarize(rank + marker + xuid)
        self.assertIsNone(report["mapping"])
        self.assertIn("category requests came from more than one game process", report["issues"])
        self.assertEqual(report["queries"]["ByRank"]["requests"], [])
        self.assertEqual(report["queries"]["ByXuid"]["requests"], [])

    def test_runtime_spec_record_must_match_verified_bytes(self):
        lines = self.rank.splitlines()
        position = next(i for i, line in enumerate(lines) if "event=sub_8214CBE8-entry" in line)
        prefix = lines[position].split("event=", 1)[0]
        raw = match_spec(self.image, 5, 0, 0x820DACE8)["spec_bytes_hex"]
        event = f"{prefix}event=stats_spec spec=820DACE8 spec_bytes="
        for value, expected in ((raw, "live_bytes_match_verified_image"), ("ff" + raw[2:], None)):
            with self.subTest(expected=expected):
                capture = lines[:position] + [event + value] + lines[position:]
                report = self.summarize(bracket("\n".join(capture), "ByRank"))
                request = report["queries"]["ByRank"]["requests"][0]
                if expected is not None:
                    self.assertEqual(request["mapping"]["spec_bytes_source"], expected)
                    self.assertEqual(request["issues"], [])
                else:
                    self.assertIn(
                        "live spec bytes disagree with the verified image record", request["issues"]
                    )

    def test_request_window_cannot_reuse_a_prior_processed_category(self):
        report = self.summarize(self.rank + "\n" + bracket("", "ByRank"))
        self.assertEqual(report["queries"]["ByRank"]["requests"], [])
        self.assertIsNone(report["mapping"])

    def test_terminal_begin_displays_complete_transaction_forensics_only(self):
        report = self.summarize(begin_only(self.rank, "ByRank"))
        rank = report["queries"]["ByRank"]
        self.assertEqual(rank["window_status"], "unclosed_window")
        self.assertEqual(rank["marker_lines"], [1, None])
        self.assertEqual(rank["requests"][0]["mapping"]["view_id"], 13)
        self.assertEqual(report["status"], "request_mapping_incomplete")
        self.assertIsNone(report["mapping"])

    def test_unclosed_window_cannot_use_transaction_before_its_begin(self):
        report = self.summarize(self.rank + "\n" + begin_only("", "ByRank"))
        self.assertEqual(report["queries"]["ByRank"]["requests"], [])
        self.assertIsNone(report["mapping"])

    def test_later_foreign_marker_suppresses_unclosed_window(self):
        foreign = bracket(self.rank, "ByRank").replace("category=TraceRoute", "category=Ignition")
        report = self.summarize(begin_only(self.rank, "ByRank") + foreign)
        self.assertNotIn("ByRank", report["queries"])
        self.assertIsNone(report["mapping"])

    def test_unclosed_window_suppresses_two_game_processes_even_with_one_incomplete(self):
        other_begin = self.rank.splitlines()[0]
        pid = parse_log(other_begin)[0].pid
        other_begin = re.sub(rf" {pid} (?=\d+ I )", " 98765 ", other_begin)
        report = self.summarize(begin_only(self.rank + "\n" + other_begin, "ByRank"))
        self.assertEqual(report["queries"]["ByRank"]["window_status"], "unclosed_window")
        self.assertEqual(report["queries"]["ByRank"]["requests"], [])
        self.assertIn("category requests came from more than one game process", report["issues"])

    def test_live_ignition_partial_window_keeps_empty_provider_shape(self):
        if not IGNITION_LOG.is_file():
            self.skipTest("real Ignition capture unavailable")
        report = summarize_category(IGNITION_LOG.read_text(encoding="utf-8-sig"), "Ignition", self.image)
        rank = report["queries"]["ByRank"]
        self.assertEqual(rank["window_status"], "unclosed_window")
        request = rank["requests"][0]
        self.assertEqual(request["mapping"]["ui_selector"], 0)
        self.assertEqual(request["mapping"]["manager_selector"], 0)
        self.assertEqual(request["mapping"]["template_index"], 3)
        self.assertEqual(request["mapping"]["spec_address"], "0x820DAE80")
        self.assertEqual(request["mapping"]["view_id"], 16)
        self.assertEqual(request["mapping"]["requested_columns"], [1])
        self.assertEqual(request["request"]["pivot"], 1)
        self.assertEqual(request["provider"]["required_bytes"], 24)
        self.assertFalse(request["candidate_response"])
        self.assertEqual(request["enumeration"]["scope"], "empty_view_observed")
        self.assertEqual(request["enumeration"]["returned_rows"], 0)
        self.assertIsNone(report["mapping"])

    def ignition_observe_fixtures(self):
        raw = IGNITION_CLOSED / "leaderboard-category.logcat.txt"
        observe = IGNITION_CLOSED / "xam-observe.jsonl"
        if not raw.is_file() or not observe.is_file():
            self.skipTest("closed Ignition capture and observer log unavailable")
        rows = [json.loads(line) for line in observe.read_text(encoding="utf-8-sig").splitlines()]
        data = [row for row in rows if row["event"] == "xam_result"]
        return raw.read_text(encoding="utf-8-sig"), data

    def bound_ignition(self, raw, observations, offset="+08:00"):
        observe_text = "\n".join(json.dumps(event) for event in observations)
        return summarize_category(raw, "Ignition", self.image, observe_text, parse_utc_offset(offset))

    def test_live_ignition_binds_same_address_to_two_distinct_empty_prefixes(self):
        raw, observed = self.ignition_observe_fixtures()
        report = self.bound_ignition(raw, observed)
        self.assertEqual(report["issues"], [])
        self.assertEqual(report["status"], "request_mapping_verified")
        results = [report["queries"][mode]["requests"][0]["observe_result"] for mode in ("ByRank", "ByXuid")]
        self.assertNotEqual(results[0]["observer_line"], results[1]["observer_line"])
        self.assertNotEqual(results[0]["timestamp_utc"], results[1]["timestamp_utc"])
        for result in results:
            self.assertEqual(result["scope"], "empty_view_prefix_verified")
            self.assertEqual(result["view_id"], 16)
            self.assertEqual(result["returned_rows"], 0)
            self.assertEqual(result["provider_bytes"], 24)
            self.assertEqual(result["ignored_capacity_tail_bytes"], 2640)
            self.assertEqual(result["first_view_ptr"], "0xBBA46F50")
            self.assertEqual(result["rows_ptr"], "0xBBA46F60")
        self.assertEqual(results[0]["prefix_hex"], results[1]["prefix_hex"])
        self.assertFalse(report["result_payload_fully_verified"])
        self.assertFalse(report["production_semantics_verified"])

    def test_explicit_observer_evidence_rejects_wrong_timezone_and_buffer(self):
        raw, observed = self.ignition_observe_fixtures()
        wrong_offset = self.bound_ignition(raw, observed, "+00:00")
        self.assertIsNone(wrong_offset["mapping"])
        self.assertEqual(wrong_offset["observe_evidence"]["bound_observer_lines"], [])

        observed[0]["buffer_address"] += 4
        wrong_buffer = self.bound_ignition(raw, observed)
        self.assertIsNone(wrong_buffer["mapping"])
        rank = wrong_buffer["queries"]["ByRank"]["requests"][0]
        self.assertEqual(rank["observe_result"]["status"], "unverified")
        xuid = wrong_buffer["queries"]["ByXuid"]["requests"][0]
        self.assertEqual(xuid["observe_result"]["status"], "provider_prefix_verified")

    def test_prefix_checks_validate_view_and_leave_capacity_tail_uninterpreted(self):
        raw, observed = self.ignition_observe_fixtures()
        data_hex = observed[0]["data_hex"]
        observed[0]["data_hex"] = data_hex[:48] + "ff" * ((len(data_hex) - 48) // 2)
        tail_only = self.bound_ignition(raw, observed)
        self.assertEqual(tail_only["status"], "request_mapping_verified")

        changed = bytearray.fromhex(observed[0]["data_hex"])
        changed[11] = 17
        observed[0]["data_hex"] = changed.hex()
        wrong_view = self.bound_ignition(raw, observed)
        self.assertIsNone(wrong_view["mapping"])
        self.assertTrue(any("observer empty view disagrees" in issue for issue in wrong_view["issues"]))

    def test_duplicate_observer_result_is_ambiguous(self):
        raw, observed = self.ignition_observe_fixtures()
        report = self.bound_ignition(raw, [*observed, observed[0]])
        self.assertIsNone(report["mapping"])
        self.assertTrue(any("expected one observer result" in issue for issue in report["issues"]))

    def test_explicit_observer_evidence_requires_actual_request_lifetime(self):
        raw, observed = self.ignition_observe_fixtures()
        # Still inside ByRank's marker window, outside the actual same-address request.
        observed[0]["timestamp_utc"] = "2026-11-21T07:19:49.000Z"
        report = self.bound_ignition(raw, observed)
        self.assertIsNone(report["mapping"])
        self.assertEqual(report["queries"]["ByRank"]["requests"][0]["observe_result"]["status"], "unverified")

    def test_zero_view_observer_prefix_never_reads_stale_synthetic_rows(self):
        rank = "\n".join(line for line in self.rank.splitlines() if "event=candidate_response" not in line)
        rank = rank.replace("view_count=1", "view_count=0")
        marker = "100 100 I HLEIG-LB-CAPTURE: category=TraceRoute query=ByRank"
        raw = f"11-21 14:50:00.000 {marker} phase=begin\n{rank}\n11-21 14:50:10.000 {marker} phase=end\n"
        base = 0xBBA46F48
        header = struct.pack(">II", 0, base + 8)
        observed = {
            "schema_version": 1,
            "event": "xam_result",
            "source": "XamEnumerate",
            "status": "observed",
            "timestamp_utc": "2026-11-21T06:50:04.458Z",
            "buffer_address": base,
            "capacity": 2664,
            "data_size": 2664,
            "header_view_count": 0,
            "header_first_view_ptr": base + 8,
            "header_first_view_offset": 8,
            "data_hex": header.hex() + "ff" * (2664 - len(header)),
        }
        report = summarize_category(raw, "TraceRoute", self.image, json.dumps(observed))
        bound = report["queries"]["ByRank"]["requests"][0]["observe_result"]
        self.assertEqual(bound["scope"], "empty_header_prefix_verified")
        self.assertEqual(bound["provider_bytes"], 8)
        self.assertEqual(bound["ignored_capacity_tail_bytes"], 2656)
        self.assertEqual(bound["prefix_hex"], header.hex())
        self.assertIsNone(report["mapping"])

    def test_wrong_enumerator_handle_is_not_attributed_to_valid_request(self):
        rank = self.rank.replace("handle=F80000DC", "handle=F80000DD")
        report = self.summarize(bracket(rank, "ByRank"))
        request = report["queries"]["ByRank"]["requests"][0]
        self.assertTrue(any("enumeration buffer, handle, or order" in issue for issue in request["issues"]))

    def test_zero_views_can_be_observed_with_unreadable_unreferenced_fields(self):
        lines = [
            line for line in self.rank.splitlines() if "event=candidate_response" not in line
        ]
        rank = "\n".join(lines).replace("view_count=1", "view_count=0")
        report = self.summarize(bracket(rank, "ByRank"))
        request = report["queries"]["ByRank"]["requests"][0]
        self.assertFalse(request["candidate_response"])
        self.assertEqual(request["enumeration"]["scope"], "empty_header_observed")
        self.assertNotIn("returned_rows", request["enumeration"])

    def test_spec_address_recovers_nonzero_index_and_explicit_columns(self):
        spec = EXPECTED_TABLE_POINTERS[2] + 51 * TEMPLATE_STRIDE
        match = match_spec(self.image, 51, 1, spec)
        self.assertEqual(match["template_index"], 51)
        self.assertEqual(match["view_id"], 64)
        self.assertEqual(match["requested_columns"], [1, 2])
        with self.assertRaisesRegex(ValueError, "off-grid"):
            match_spec(self.image, 51, 1, spec + 1)


if __name__ == "__main__":
    unittest.main()
