"""Prepare the iOS input overlay against the verified R16.8-font source pair."""
from pathlib import Path
from hashlib import sha256
import sys

HERE = Path(__file__).resolve().parent
BASE = {
    "host_client.gd": "f1a9d39fca3d8e601630d6d069e771d5fab93a5d15c32c62e19102da6f394771",
    "ios_lan_debug.gd": "ed2b1e4e5ef8b4bbaf0128fd222b7d7f23877b140557cf587c38110cea72dc7a",
}

def change(source, old, new, count=1):
    assert source.count(old) == count, old
    return source.replace(old, new)

def lobby(source):
    source = change(source, "\t_prepare_import(box)\n",
                    "\t_prepare_import(box)\n\t_configure_feedback(box)\n")
    source = change(source, "\n\t_card.hide()\n", "\n\t_handoff_input()\n\t_card.hide()\n")
    source = change(source, "\t\t\t_card.hide()\n",
                    "\t\t\t_handoff_input()\n\t\t\t_card.hide()\n")
    source = change(source, "\t_card.show()\n", "\t_debug_button.show()\n\t_card.show()\n", 3)
    source = change(source, "\t_cold_relaunch_required = true\n",
                    "\t_cold_relaunch_required = true\n\tstop_feedback()\n")
    source = change(source, "\tfor control: Control in [_invitation,",
                    "\tfor control: Control in [_controller_feedback, _device_feedback, _invitation,")
    source = change(source, "func _exit_tree() -> void:\n",
                    "func _exit_tree() -> void:\n\tstop_feedback()\n")
    return source.rstrip() + "\n\n" + (HERE / "lobby-input.gd.inc").read_text(encoding="utf-8")

def host(source):
    source = change(source, "\t_portable_started = false\n",
                    "\tif _portable_started and _ios_lan_debug != null:\n"
                    "\t\t_reset_buttons()\n\t_portable_started = false\n")
    source = change(source, "func _reset_buttons() -> void:\n",
                    "func _reset_buttons() -> void:\n"
                    "\tif _ios_lan_debug != null:\n"
                    "\t\t_ios_lan_debug.stop_feedback()\n"
                    "\t\t_touch_pad_buttons = 0\n"
                    "\t\t_touch_pad_stick = Vector2.ZERO\n"
                    "\t\t_touch_trigger = 0\n"
                    "\t\t_touch_left_trigger = 0\n")
    source = change(source, "\t_touch_left_trigger = left_trigger\n\t_send_campaign_pad()",
                    "\t_touch_left_trigger = left_trigger\n\t_send_campaign_pad(-1)")
    source = change(source, "func _send_campaign_pad() -> void:",
                    "func _send_campaign_pad(feedback_device := -2) -> void:")
    source = change(source, "\t\t_campaign_pad = next\n",
                    """		if (_ios_lan_debug != null and feedback_device >= -1 and _portable_started
				and _portable_draws_ready and _story_resume == null
				and _assistant_pause_action.is_empty() and not _story_warm_reloading):
			var pressed := (next.x & ~_campaign_pad.x & 0xf310) != 0
			var triggered := (trigger >= 128 and _campaign_pad.w < 128
					or left_trigger >= 128 and _campaign_left_trigger < 128)
			if pressed or triggered:
				_ios_lan_debug.pulse_feedback(feedback_device)
		_campaign_pad = next
""")
    source = change(source, "func _unhandled_input(event: InputEvent) -> void:",
                    """func _input(event: InputEvent) -> void:
	# The iOS lobby and the original game own disjoint input phases.
	if (_ios_lan_debug == null or not _portable_started
			or not (event is InputEventJoypadButton or event is InputEventJoypadMotion)):
		return
	get_viewport().set_input_as_handled()
	if _story_resume == null and _assistant_pause_action.is_empty() and not _story_warm_reloading:
		_unhandled_input(event)

func _unhandled_input(event: InputEvent) -> void:""")
    source = change(source, "\t\t_send_campaign_pad()\n\t\thandled = true",
                    "\t\t_send_campaign_pad(event.device)\n\t\thandled = true", 2)
    source = change(source, "\t\t\t_send_buttons()\n\t\t\thandled = true",
                    """			if _ios_lan_debug != null and _portable_started:
				_send_campaign_pad(event.device)
			else:
				_send_buttons()
			handled = true""")
    return source

def prepare(inputs):
    assert {k: sha256(v).hexdigest() for k, v in inputs.items()} == BASE
    return {key: transform(inputs[key].decode("utf-8")).encode("utf-8")
            for key, transform in [("host_client.gd", host), ("ios_lan_debug.gd", lobby)]}

if __name__ == "__main__":
    folder, target = map(Path, sys.argv[1:3])
    data = prepare({name: (folder / name).read_bytes() for name in BASE})
    target.mkdir(parents=True, exist_ok=True)
    for name, body in data.items():
        (target / name).write_bytes(body)
