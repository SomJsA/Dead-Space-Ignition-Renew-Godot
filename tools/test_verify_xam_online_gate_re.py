#!/usr/bin/env python3
"""Unit tests for the XAM online-gate evidence verifier."""
from __future__ import annotations

import copy
import json
from pathlib import Path
import tempfile
import unittest

import verify_xam_online_gate_re as verify


ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "analysis/xam_online_gate_re_20261121.json"


def minimal_manifest() -> dict:
    return {
        "schema": verify.SCHEMA,
        "execution": {
            "applied": False,
            "sdk_modified": False,
            "generated_modified": False,
            "production_code_modified": False,
        },
        "warning": {
            "source_kind": "title_sbn_dialog",
            "xam_message_box": False,
            "xam_error_text": False,
        },
        "patch_plan": {
            "gate": {
                "compile_macro": "HLEIG_XAM_OBSERVE_TEST_ONLY",
                "runtime_env": "HLEIG_XAM_PROFILE_ONLINE",
                "effective_live_signin_state": 2,
                "privilege_masks": [252, 251],
                "synthetic_xuid_required": True,
                "real_account_material": False,
            },
            "patch_points": [
                {"function": "XamUserGetSigninState_entry"},
                {"function": "XamUserGetSigninInfo_entry"},
                {"function": "XamUserCheckPrivilege_entry"},
            ],
        },
        "stats_ordering": {
            "gate_precedes_stats": True,
            "read_and_enumerator_are_alternatives": True,
        },
        "residual_online_identity_predicate": {
            "synthetic_identity": "0xB13EBABEBABEBABE",
            "predicate_result": "sub_824BBC20 returns false for the synthetic value",
            "stats_entry_cross_check": "sub_824B69A0 uses this as a reject marker",
        },
        "baseline_values": {
            "sdk_signin_state": 1,
            "sdk_online_enabled": 1,
            "sdk_membership_tier": 6,
            "sdk_privilege_output": 0,
            "project_online_enabled": False,
            "project_membership_tier": 0,
        },
    }


class ManifestValidationTests(unittest.TestCase):
    def test_minimal_manifest_is_accepted(self) -> None:
        verify.validate_manifest_shape(minimal_manifest())

    def test_applied_patch_is_rejected(self) -> None:
        manifest = minimal_manifest()
        manifest["execution"]["applied"] = True
        with self.assertRaisesRegex(
            verify.VerificationError, "applied must be false"
        ):
            verify.validate_manifest_shape(manifest)

    def test_wrong_runtime_gate_is_rejected(self) -> None:
        manifest = minimal_manifest()
        manifest["patch_plan"]["gate"]["runtime_env"] = "ALWAYS_ON"
        with self.assertRaisesRegex(
            verify.VerificationError, "wrong runtime environment gate"
        ):
            verify.validate_manifest_shape(manifest)

    def test_real_account_material_is_rejected(self) -> None:
        manifest = minimal_manifest()
        manifest["patch_plan"]["gate"]["real_account_material"] = True
        with self.assertRaisesRegex(
            verify.VerificationError, "real account material"
        ):
            verify.validate_manifest_shape(manifest)

    def test_stats_paths_cannot_be_documented_as_sequential(self) -> None:
        manifest = minimal_manifest()
        manifest["stats_ordering"][
            "read_and_enumerator_are_alternatives"
        ] = False
        with self.assertRaisesRegex(
            verify.VerificationError, "must be documented as alternatives"
        ):
            verify.validate_manifest_shape(manifest)

    def test_identity_predicate_polarity_must_remain_explicit(self) -> None:
        manifest = minimal_manifest()
        manifest["residual_online_identity_predicate"][
            "stats_entry_cross_check"
        ] = "the synthetic XUID is rejected"
        with self.assertRaisesRegex(
            verify.VerificationError, "reject-marker semantics"
        ):
            verify.validate_manifest_shape(manifest)

    def test_parse_int_accepts_hex_and_decimal(self) -> None:
        self.assertEqual(verify.parse_int("0x87BB", "offset"), 0x87BB)
        self.assertEqual(verify.parse_int("251", "mask"), 251)
        self.assertEqual(verify.parse_int(0xFB, "app"), 251)

    def test_screenshot_dimensions_are_read_from_jpeg(self) -> None:
        path = (
            ROOT
            / "artifacts/xam-observe-20261121/menu-probe/"
              "09-trace-leaderboard-12s-small.jpg"
        )
        self.assertEqual(verify.jpeg_dimensions(path), (1280, 800))

    def test_modified_manifest_does_not_mutate_original(self) -> None:
        manifest = minimal_manifest()
        changed = copy.deepcopy(manifest)
        changed["execution"]["applied"] = True
        self.assertFalse(manifest["execution"]["applied"])
        self.assertTrue(changed["execution"]["applied"])

    def test_workspace_manifest_structure(self) -> None:
        payload = json.loads(MANIFEST.read_text(encoding="utf-8"))
        verify.validate_manifest_shape(payload)


class EvidenceIntegrationTests(unittest.TestCase):
    def test_full_workspace_evidence(self) -> None:
        manifest = verify.verify(ROOT)
        self.assertEqual(manifest["schema"], verify.SCHEMA)
        self.assertEqual(
            manifest["warning"]["sbn"]["warning_pattern_offset"], "0x87BB"
        )
        self.assertIn(
            "before any XUserReadStats",
            manifest["stats_ordering"]["ordering_statement"],
        )

    def test_manifest_json_round_trip(self) -> None:
        payload = json.loads(MANIFEST.read_text(encoding="utf-8"))
        encoded = json.dumps(payload, ensure_ascii=True, sort_keys=True)
        self.assertEqual(json.loads(encoded)["schema"], verify.SCHEMA)

    def test_bad_json_is_reported(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "bad.json"
            path.write_text("{", encoding="utf-8")
            with self.assertRaisesRegex(
                verify.VerificationError, "invalid JSON"
            ):
                verify.read_json(path)


if __name__ == "__main__":
    unittest.main()
