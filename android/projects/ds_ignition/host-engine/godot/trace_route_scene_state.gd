extends RefCounted
## Presents the native chase as a scene state with stable slots and live actor removal.
## Positions are native track coordinates. The consumer owns the scene projection.

signal changed

const WAITING := 0
const RUNNING := 1
const FINISHED := 2
const RETIRED := 3

var generation := 0
var phase := WAITING
var mode := ""
var course := ""
var level := 0
var step := -1
var actors_by_slot: Dictionary[int, Dictionary] = {}
var campaign_result := 0
var winning_seat := 0
var _revision := 0

func apply(event: Dictionary) -> bool:
	if event.is_empty() or int(event.revision) <= _revision:
		return false
	_revision = event.revision
	if generation != int(event.generation):
		generation = event.generation
		step = -1
		campaign_result = 0
		winning_seat = 0
	phase = event.phase
	mode = event.mode
	course = event.get("course", "")
	level = event.get("level", 0)
	actors_by_slot.clear()
	if phase == RUNNING or phase == FINISHED:
		step = event.step
		if mode == "campaign":
			campaign_result = event.result
			for actor: Dictionary in event.actors:
				actors_by_slot[actor.original_slot] = actor
		else:
			winning_seat = event.winner
			for player: Dictionary in event.players:
				actors_by_slot[int(player.seat) - 1] = player
	changed.emit()
	return true
