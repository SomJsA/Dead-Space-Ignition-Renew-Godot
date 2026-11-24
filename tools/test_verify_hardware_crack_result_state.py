import json
import tempfile
import unittest
from pathlib import Path

from verify_hardware_crack_result_state import STATE_NAMES, verify


SUCCESS_EVENT = (
    "I/HLEIG-HWC-SHADOW: event=state owner=BB74A1A0 event=26 "
    "name=State_HWCLevelComplete caller=82482110\n"
)
SUCCESS_REVOKE = (
    "I/HLEIG-HWC-SHADOW: event=completion_revoke "
    "owner=BB74A1A0 caller=82482110\n"
)
SUCCESS_STATE = (
    "I/HLEIG-HWC-SHADOW: Hardware Crack shadow sampled generation=3 "
    "sequence=500 scene=BB74A534 owner=BB74A1A0 grid=10x8 player=0 "
    "updates=200 level_container=00000000 guest_update_epoch=500 "
    "identity_flags=0000000E path_hash=75923D56665FA004 cursor=5,4 "
    "latch=0 latch_timer=0.000 cell_type=2 cell_owner=0 cell_active89=1 "
    "cell_flags=00,00,00,00 receivers=3,3:4:1;1,7:5:1 "
    "occupied=3,3:4:0:1:00:00:00:00;1,7:5:0:1:00:00:00:00 "
    "active_4_5_6=2/2 active_13_14=0/0\n"
    "I/HLEIG-HWC-SHADOW: state owner=BB74A1A0 mode12=0 active44=0 "
    "power=599.983\n"
)
RETRY_SNAPSHOT = (
    "I/HLEIG-HWC-SHADOW: Hardware Crack shadow sampled generation=3 "
    "sequence=500 scene=BB74A534 owner=BB74A1A0 grid=10x8 player=0 "
    "updates=200 level_container=00000000 guest_update_epoch=500 "
    "identity_flags=0000000E path_hash=75923D56665FA004 cursor=5,4 "
    "latch=0 latch_timer=0.000 cell_type=0 cell_owner=-1 "
    "cell_active89=0 cell_flags=00,00,00,00 receivers=none "
    "occupied=none\n"
)
RETRY_GENERATION_BEFORE = (
    "I/HLEIG-HWC-SHADOW: Level identity accepted=1 reason=ok "
    "generation=3 path=Hack_1_3.crack\n"
)
RETRY_GENERATION_AFTER = (
    "I/HLEIG-HWC-SHADOW: Level identity accepted=1 reason=ok "
    "generation=4 path=Hack_1_3.crack\n"
)


class VerifyHardwareCrackResultStateTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tempdir = tempfile.TemporaryDirectory()
        self.root = Path(self.tempdir.name)

    def tearDown(self) -> None:
        self.tempdir.cleanup()

    def write(self, name: str, text: str) -> Path:
        path = self.root / name
        path.write_text(text, encoding="utf-8")
        return path

    def write_gate(self, board_ok: bool = True) -> Path:
        records = [
            {"ok": True, "mode": "generic"},
            {"ok": board_ok, "mode": "hardware-crack-board"},
        ]
        return self.write(
            "frame-gates.jsonl",
            "\n".join(json.dumps(record) for record in records) + "\n",
        )

    def test_success_requires_all_result_gates(self) -> None:
        log = self.write(
            "success.log", SUCCESS_EVENT + SUCCESS_STATE + SUCCESS_REVOKE
        )
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="success"
        )
        self.assertTrue(report["ok"])
        self.assertTrue(report["classification"]["success"])
        self.assertTrue(report["classification"]["receiver_gate_ready"])
        self.assertTrue(report["classification"]["stable_positive_power"])
        self.assertEqual(report["classification"]["verdict"], "success")

    def test_event26_alone_is_not_success(self) -> None:
        log = self.write("event26.log", SUCCESS_EVENT + SUCCESS_REVOKE)
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="success"
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["receiver_gate_ready"])
        self.assertFalse(report["classification"]["stable_positive_power"])

    def test_action_and_negative_power_are_not_result(self) -> None:
        log = self.write(
            "actions.log",
            "I/HLEIG-HWC-SHADOW: event=state owner=BB74A1A0 event=19 "
            "name=State_HWCPlaceMirror caller=82481A08\n"
            "I/HLEIG-HWC-SHADOW: state owner=BB74A1A0 mode12=0 "
            "active44=0 power=-1.767\n",
        )
        report = verify([log], expect="auto")
        self.assertFalse(report["classification"]["success"])
        self.assertEqual(report["classification"]["verdict"], "no_result")
        self.assertEqual(
            report["log_evidence"]["power"]["negative_or_zero_ignored"], 1
        )

    def test_state_restart_is_retry_candidate_not_success(self) -> None:
        log = self.write(
            "retry.log",
            RETRY_GENERATION_BEFORE
            + "I/HLEIG-HWC-SHADOW: event=state owner=BB74A1A0 event=12 "
            "name=State_Restart caller=8246C680\n"
            + RETRY_SNAPSHOT
            + RETRY_GENERATION_AFTER,
        )
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="retry"
        )
        self.assertTrue(report["ok"])
        self.assertTrue(report["classification"]["retry_candidate"])
        self.assertFalse(report["classification"]["success"])

    def test_retry_requires_generation_advance_after_restart(self) -> None:
        log = self.write(
            "retry.log",
            "I/HLEIG-HWC-SHADOW: Hardware Crack shadow sampled generation=3 "
            "sequence=500 scene=BB74A534 owner=BB74A1A0 grid=10x8 player=0 "
            "updates=200 level_container=00000000 guest_update_epoch=500 "
            "identity_flags=0000000E path_hash=75923D56665FA004 cursor=5,4 "
            "latch=0 latch_timer=0.000 cell_type=0 cell_owner=-1 "
            "cell_active89=0 cell_flags=00,00,00,00 receivers=none "
            "occupied=none\n"
            "I/HLEIG-HWC-SHADOW: event=state owner=BB74A1A0 event=12 "
            "name=State_Restart caller=8246C680\n"
            "I/HLEIG-HWC-SHADOW: Level identity accepted=1 reason=ok "
            "generation=3 path=Hack_1_3.crack\n",
        )
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="retry"
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["retry_candidate"])

    def test_unrelated_restart_is_not_hwc_retry(self) -> None:
        log = self.write(
            "retry.log",
            "I/HLEIG-HWC-SHADOW: Hardware Crack shadow sampled generation=3 "
            "sequence=500 scene=BB74A534 owner=BB74A1A0 grid=10x8 player=0 "
            "updates=200 level_container=00000000 guest_update_epoch=500 "
            "identity_flags=0000000E path_hash=75923D56665FA004 cursor=5,4 "
            "latch=0 latch_timer=0.000 cell_type=0 cell_owner=-1 "
            "cell_active89=0 cell_flags=00,00,00,00 receivers=none "
            "occupied=none\n"
            "I/HLEIG-HWC-SHADOW: event=state owner=CCCCCCCC event=12 "
            "name=State_Restart caller=8246C680\n",
        )
        report = verify([log], expect="auto")
        self.assertFalse(report["classification"]["retry_candidate"])

    def test_failure_state_is_not_invented(self) -> None:
        log = self.write("failure.log", "natural timeout without state log\n")
        report = verify([log], expect="failure")
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["failure_observed"])
        self.assertIn("no dedicated", report["expectation"]["reason"])

    def test_failure_marker_can_confirm_observed_guest_ui(self) -> None:
        log = self.write("failure.log", "UI text: Hardware Crack failed\n")
        report = verify(
            [log],
            frame_gate_path=self.write_gate(True),
            expect="failure",
            failure_markers=["Hardware Crack failed"],
        )
        self.assertTrue(report["ok"])
        self.assertTrue(report["classification"]["failure_observed"])

    def test_failure_marker_without_visual_gate_is_not_accepted(self) -> None:
        log = self.write("failure.log", "UI text: Hardware Crack failed\n")
        report = verify(
            [log],
            expect="failure",
            failure_markers=["Hardware Crack failed"],
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["visual_guard_passed"])

    def test_last_failed_board_gate_rejects_success(self) -> None:
        log = self.write(
            "success.log", SUCCESS_EVENT + SUCCESS_STATE + SUCCESS_REVOKE
        )
        report = verify(
            [log], frame_gate_path=self.write_gate(False), expect="success"
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["frame_guard_passed"])

    def test_last_transition_failure_rejects_success(self) -> None:
        log = self.write(
            "success.log", SUCCESS_EVENT + SUCCESS_STATE + SUCCESS_REVOKE
        )
        path = self.write(
            "frame-gates.jsonl",
            "\n".join(
                json.dumps(record)
                for record in (
                    {"ok": True, "mode": "generic"},
                    {"ok": True, "mode": "hardware-crack-board"},
                    {"ok": False, "mode": "generic"},
                )
            )
            + "\n",
        )
        report = verify([log], frame_gate_path=path, expect="success")
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["frame_guard_passed"])

    def test_success_requires_same_owner_power_and_snapshot(self) -> None:
        mismatched = (
            SUCCESS_EVENT
            + SUCCESS_STATE.replace("owner=BB74A1A0", "owner=CCCCCCCC")
            + SUCCESS_REVOKE
        )
        log = self.write("mismatched.log", mismatched)
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="success"
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["success"])

    def test_completion_revoke_alone_is_not_fallback(self) -> None:
        log = self.write("fallback.log", SUCCESS_EVENT + SUCCESS_REVOKE)
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="fallback"
        )
        self.assertFalse(report["ok"])
        self.assertFalse(report["classification"]["fallback_after_result"])

    def test_phase_fallback_after_completion_revoke_is_bound(self) -> None:
        log = self.write(
            "fallback.log",
            SUCCESS_EVENT
            + SUCCESS_REVOKE
            + "I/HLEIG-HWC-SHADOW: phase=fallback owner=BB74A1A0\n",
        )
        report = verify(
            [log], frame_gate_path=self.write_gate(True), expect="fallback"
        )
        self.assertTrue(report["ok"])
        self.assertTrue(report["classification"]["fallback_after_result"])

    def test_save_progress_requires_manager_event_and_changed_payload(self) -> None:
        before = self.write(
            "before.txt",
            "a" * 64 + " files/user/x/SaveGame/vt3_save.bin\n"
            + "b" * 64 + " files/user/x/Headers/SaveGame.header\n",
        )
        unchanged = self.write(
            "after-same.txt",
            "a" * 64 + " files/user/x/SaveGame/vt3_save.bin\n"
            + "b" * 64 + " files/user/x/Headers/SaveGame.header\n",
        )
        changed = self.write(
            "after-changed.txt",
            "c" * 64 + " files/user/x/SaveGame/vt3_save.bin\n"
            + "b" * 64 + " files/user/x/Headers/SaveGame.header\n",
        )
        no_event = self.write("no-event.log", "no save boundary\n")
        with_event = self.write(
            "save.log",
            "I/HLEIG-SAVE-TRACE: event=frontend_save_start_before r3=1\n",
        )

        no_progress = verify(
            [with_event], save_before_path=before, save_after_path=unchanged
        )
        self.assertFalse(
            no_progress["save_evidence"]["save_progress_candidate"]
        )
        no_manager = verify(
            [no_event], save_before_path=before, save_after_path=changed
        )
        self.assertFalse(
            no_manager["save_evidence"]["save_progress_candidate"]
        )
        progress = verify(
            [with_event], save_before_path=before, save_after_path=changed
        )
        self.assertTrue(progress["save_evidence"]["save_progress_candidate"])

    def test_state_names_are_frozen(self) -> None:
        self.assertEqual(STATE_NAMES[12], "State_Restart")
        self.assertEqual(STATE_NAMES[26], "State_HWCLevelComplete")
        self.assertEqual(STATE_NAMES[31], "State_HWCLoadFile")


if __name__ == "__main__":
    unittest.main()
