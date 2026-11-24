import json
import unittest

from room_network_acceptance import RoomNetworkAcceptance


class ApiError(Exception):
    def __init__(self, status, code, message):
        super().__init__(message)
        self.status, self.code = status, code


class RoomNetworkAcceptanceTest(unittest.TestCase):
    def setUp(self):
        self.now = 1000
        self.delays, self.events, self.commits = [], [], []
        self.room = {"room_id": "room", "round": 1}
        self.stress = self.make_scenario(True)
        self.stress("loaded", "windows", "sample_device_key", {**self.room, "initial_state": "f" * 64})

    def make_scenario(self, stress, *, outage_controls=False):
        return RoomNetworkAcceptance(self.dispatch, ApiError, self.events.append, stress=stress,
                                     outage_seat=2, outage_controls=outage_controls,
                                     clock=lambda: self.now, delay=self.delays.append)

    def dispatch(self, operation, platform, device, payload):
        self.commits.append(operation)
        return {**self.room, "phase": "running", "control": None, "end": None, "mode": "trace-route",
                "level": 1, "next_frame": 240, "slot": 2 if "guest_key" in payload else 1,
                "players": [{"slot": seat, "loaded": True, "ready": True} for seat in (1, 2)]}

    def test_delay_spikes_once_per_seat(self):
        inputs = {**self.room, "after": 123}
        for _ in range(2):
            self.stress("inputs", "windows", "sample_device_key", inputs)
            self.stress("inputs", "", "", {**inputs, "guest_key": "sample_guest_key"})
        self.assertTrue(all(.680 <= value <= .729 for value in self.delays[:2]))
        self.assertTrue(all(.130 <= value <= .179 for value in self.delays[2:]))
        spikes = [event for event in self.events if event["event"] == "latency-spike"]
        self.assertEqual([value["slot"] for value in spikes], [1, 2])

    def test_outage_rejects_only_selected_inputs_before_commit(self):
        guest = {**self.room, "after": 240, "guest_key": "sample_guest_key"}
        host = {key: value for key, value in guest.items() if key != "guest_key"}
        for _ in range(2):
            with self.assertRaises(ApiError) as caught:
                self.stress("inputs", "", "", guest)
            self.assertEqual((caught.exception.status, caught.exception.code),
                             (503, "acceptance_input_outage"))
        self.stress("inputs", "windows", "sample_device_key", host)
        self.stress("state", "", "", guest)
        self.assertEqual(self.commits, ["loaded", "inputs", "state"])
        self.now += 4
        self.stress("inputs", "", "", guest)
        self.assertEqual(self.commits[-1], "inputs")
        end = next(event for event in self.events if event["event"] == "input-outage-end")
        self.assertEqual((end["slot"], end["duration_ms"], end["rejected_inputs"]), (2, 4000, 2))

    def test_reply_loss_is_after_commit_and_logs_no_credentials(self):
        finish = {**self.room, "frame": 239, "winner": 2, "state_hash": "a" * 64,
                  "guest_key": "sample_guest_key"}
        with self.assertRaises(ApiError) as caught:
            self.stress("finish", "", "sample_device_key", finish)
        self.assertEqual(caught.exception.code, "acceptance_lost_reply")
        self.assertEqual(self.commits[-1], "finish")
        self.assertEqual(self.stress("finish", "", "sample_device_key", finish)["slot"], 2)
        joined_log = json.dumps(self.events)
        self.assertNotIn("sample_guest_key", joined_log)
        self.assertNotIn("sample_device_key", joined_log)

    def test_outage_can_block_start_control_for_only_one_seat(self):
        stress = self.make_scenario(True, outage_controls=True)
        host = {**self.room, "after": 240}
        guest = {**host, "guest_key": "sample_guest_key"}
        stress("inputs", "windows", "", host)
        with self.assertRaises(ApiError):
            stress("inputs", "", "", guest)
        with self.assertRaises(ApiError) as caught:
            stress("pause", "", "", guest)
        self.assertEqual(caught.exception.code, "acceptance_control_outage")
        self.assertEqual(self.commits[-1], "inputs")
        stress("pause", "windows", "", host)
        self.now += 4
        stress("inputs", "", "", guest)
        receipt = next(event for event in self.events if event["event"] == "input-outage-end")
        self.assertEqual(receipt["rejected_controls"], 1)

    def test_clean_profile_preserves_request_timing(self):
        clean = self.make_scenario(False)
        payload = {**self.room, "after": 240, "guest_key": "sample_guest_key"}
        clean("inputs", "", "", payload)
        self.assertFalse(self.delays)
        self.assertEqual(self.commits[-1], "inputs")
