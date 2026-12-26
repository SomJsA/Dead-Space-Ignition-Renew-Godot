"""Apply only the iOS dual-motor source overlay to the pinned R16.8-font-controller tree."""
from pathlib import Path
import hashlib
import json
import sys
from difflib import unified_diff

HERE = Path(__file__).resolve().parent
PINS = {
    "hosted_input.cpp": "535a237cedc0d7d82c9ed9c1963e5937d4f43d060d152fbe094c8e0aae406762",
    "godot_state_extension.cpp": "34e3843d59d9c1929e178b32c61ba54e62d547469a2ba7f3738938a24154bdf1",
    "act13_state_feed.gd": "78413df88e1704c77e65f8fcee1e4cafe63fc35d98a77dadedff93439a45fdf2",
    "host_client.gd": "0d7495c121ed71996c6fb96c0b097e0508a229fa537a0f3ec3e1ab3d53275396",
    "ios_lan_debug.gd": "fab88689c9ad620daf07c483d91a6254c680c9f542ad5ddd0d33b2de6c583b4c",
}

def sha(raw):
    return hashlib.sha256(raw).hexdigest()

def replace(body, old, new):
    assert body.count(old) == 1, old
    return body.replace(old, new)

def driver(body):
    body = replace(body, "#include <rex/platform.h>", """#include <rex/platform.h>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif""")
    body = replace(body, "std::atomic<uint64_t> hosted_pad{0};", """std::atomic<uint64_t> hosted_pad{0};
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
// One atomic read captures both motors and the request number, even when the
// guest refreshes an unchanged pair. The low 32 bits are the motor speeds.
std::atomic<uint64_t> hosted_vibration{0};
void PublishVibration(uint16_t left, uint16_t right) {
  const uint64_t motors = uint64_t(left) | (uint64_t(right) << 16);
  auto previous = hosted_vibration.load(std::memory_order_relaxed);
  for (;;) {
    const auto sequence = uint32_t((previous >> 32) + 1);
    if (hosted_vibration.compare_exchange_weak(previous, (uint64_t(sequence) << 32) | motors,
                                               std::memory_order_release, std::memory_order_relaxed)) {
      return;
    }
  }
}
#endif""")
    body = replace(body, "    ResetHostedMovieConfirm();", """    ResetHostedMovieConfirm();
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
    PublishVibration(0, 0);
#endif""")
    body = replace(body, """  Result<void> SetDeviceVibration(PadDeviceID id, const PadVibration&) override {
    return id == kHostedPad ? Ok() : Err(ErrorCategory::kNotFound, "Unknown hosted pad");
  }""", """  Result<void> SetDeviceVibration(PadDeviceID id, const PadVibration& vibration) override {
    if (id != kHostedPad) return Err(ErrorCategory::kNotFound, "Unknown hosted pad");
#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
    PublishVibration(vibration.left_motor, vibration.right_motor);
#else
    (void)vibration;
#endif
    return Ok();
  }""")
    return replace(body, "rex::IModule& HostedInputModule() {", """#if defined(TARGET_OS_IOS) && TARGET_OS_IOS
extern "C" bool hleig_hosted_pad_vibration_v1(
    uint32_t* seq, uint16_t* left, uint16_t* right) {
  if (!seq || !left || !right) return false;
  const uint64_t snapshot = hosted_vibration.load(std::memory_order_acquire);
  *seq = uint32_t(snapshot >> 32);
  *left = uint16_t(snapshot);
  *right = uint16_t(snapshot >> 16);
  return true;
}
#endif

rex::IModule& HostedInputModule() {""")

def extension(body):
    body = replace(body, "namespace {\n#if defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)", """#if defined(HLEIG_IOS_AOT) && defined(HLEIG_PORTABLE_HOSTED_TITLE)
extern "C" bool hleig_hosted_pad_vibration_v1(uint32_t*, uint16_t*, uint16_t*);
#endif

namespace {
#if defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)""")
    body = replace(body, "  bool portable_campaign_skip(const godot::String& course) {", """#if defined(HLEIG_IOS_AOT)
  godot::Dictionary portable_pad_vibration() const {
    uint32_t seq = 0;
    uint16_t left = 0, right = 0;
    if (!hleig_hosted_pad_vibration_v1(&seq, &left, &right)) return {};
    godot::Dictionary out;
    out["seq"] = static_cast<int64_t>(seq);
    out["left"] = static_cast<int64_t>(left);
    out["right"] = static_cast<int64_t>(right);
    return out;
  }
#endif

  bool portable_campaign_skip(const godot::String& course) {""")
    return replace(body, '    ClassDB::bind_method(D_METHOD("portable_campaign_skip", "course"),', """#if defined(HLEIG_IOS_AOT)
    ClassDB::bind_method(D_METHOD("portable_pad_vibration"), &HleigAct13Feed::portable_pad_vibration);
#endif
    ClassDB::bind_method(D_METHOD("portable_campaign_skip", "course"),""")

def feed(body):
    return replace(body, "func portable_campaign_skip(course: String) -> bool:", """func portable_pad_vibration() -> Dictionary:
	if _native == null or not _native.has_method("portable_pad_vibration"):
		return {}
	return _native.portable_pad_vibration()

func portable_campaign_skip(course: String) -> bool:""")

def host(body):
    body = replace(body, "\t\t_show_original_status(\"running\")\n\t\t_send_campaign_pad()\n\t\tif _mp1 != null:",
                   """		_show_original_status("running")
		_send_campaign_pad()
		if _ios_lan_debug != null:
			_ios_lan_debug.poll_feedback(_feed.portable_pad_vibration(),
					_story_resume == null and _assistant_pause_action.is_empty() and not _story_warm_reloading)
		if _mp1 != null:""")
    body = replace(body, "\t\t\tvar pressed := (next.x & ~_campaign_pad.x & 0xf310) != 0",
                   """			if feedback_device >= 0:
				_ios_lan_debug.note_pad_input(feedback_device)
			var pressed := (next.x & ~_campaign_pad.x & 0xf310) != 0""")
    body = replace(body, "\t\t_left_sticks[event.device] = stick\n\t\t_send_left_stick()",
                   """		_left_sticks[event.device] = stick
		if _ios_lan_debug != null and _portable_started and stick.length() >= 0.3:
			_ios_lan_debug.note_pad_input(event.device)
		_send_left_stick()""")
    return body

def lobby(body):
    body = replace(body, "var _rumbling_pad := -1", """var _rumbling_pad := -1
var _active_pad := -1
var _motor_sequence := -1
var _feedback_focused := true
var _discard_next_sample := false

func note_pad_input(device: int) -> void:
	if _active_pad != device:
		stop_feedback()
		_active_pad = device

func poll_feedback(sample: Dictionary, allow_output: bool) -> void:
	if sample.is_empty():
		stop_feedback()
		return
	var seq := int(sample.seq)
	if not _feedback_focused or not allow_output or not _in_game or _cold_relaunch_required \\
			or not _controller_feedback.button_pressed or _discard_next_sample:
		stop_feedback()
		_motor_sequence = seq
		_discard_next_sample = false
		return
	if seq == _motor_sequence:
		return
	_motor_sequence = seq
	var left := int(sample.left)
	var right := int(sample.right)
	if left == 0 and right == 0:
		stop_feedback()
		return
	var connected := Input.get_connected_joypads()
	var device := _active_pad
	if not connected.has(device):
		if connected.size() != 1:
			stop_feedback()
			return
		device = connected[0]
	if _rumbling_pad != device:
		stop_feedback()
	# Right is the weak motor. Bound each request if the guest omits its stop.
	Input.start_joy_vibration(device, float(right) / 65535.0, float(left) / 65535.0, 0.6)
	_rumbling_pad = device""")
    a = body.index("\tif device >= 0 and _controller_feedback.button_pressed")
    b = body.index("\tif _device_feedback.button_pressed:", a)
    body = body[:a] + body[b:]
    body = replace(body, "func pulse_feedback(device: int) -> void:", "func pulse_feedback(_device: int) -> void:")
    body = replace(body, "\tif not _in_game or _cold_relaunch_required:\n\t\treturn\n\tvar now",
                   "\tif not _feedback_focused or not _in_game or _cold_relaunch_required:\n\t\treturn\n\tvar now")
    body = replace(body, "\t\tif device == _rumbling_pad:",
                   """		if device == _active_pad:
			_active_pad = -1
		if device == _rumbling_pad:""")
    body = replace(body, "\t\t_menu_locked.clear()\n\t\t_menu_axis.clear()\n\t\tstop_feedback()",
                   """		_menu_locked.clear()
		_menu_axis.clear()
		_feedback_focused = false
		_discard_next_sample = true
		stop_feedback()
	elif what == NOTIFICATION_APPLICATION_FOCUS_IN:
		_feedback_focused = true""")
    return body

def prepare(pre, out):
    table = {}
    for name, transform in zip(PINS, [driver, extension, feed, host, lobby]):
        old = (pre / name).read_bytes()
        assert sha(old) == PINS[name], name
        src = old.decode("utf8")
        target = transform(src.replace("\r\n", "\n"))
        if "\r\n" in src:
            target = target.replace("\n", "\r\n")
        revised = target.encode("utf8")
        (out / name).write_bytes(revised)
        diff = unified_diff(src.splitlines(True), target.splitlines(True), "a/" + name, "b/" + name)
        (out / (name + ".patch")).write_bytes("".join(diff).encode("utf8"))
        table[name] = {"before": sha(old), "after": sha(revised), "bytes": len(revised)}
    (out / "SOURCE.json").write_text(json.dumps(table, indent=2) + "\n", encoding="utf8")

if __name__ == "__main__":
    pre, out = map(Path, sys.argv[1:3])
    out.mkdir(exist_ok=True)
    prepare(pre, out)
