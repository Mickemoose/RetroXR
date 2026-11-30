## Keeps a streamed book's read position in step with the server's record for this
## sign-in. Only the page the reader settles on is written, DELAY seconds after the
## last turn, with one write in flight. A failed write is retried and never blocks reading.
## A value is a page index from 0. A value equal to the page count means the book was
## read to the end, as Kavita marks a chapter read. NONE is the cover and means no progress.
class_name BookServerProgress
extends RefCounted


const NONE := -1
const DELAY := 2.0
const RETRY := 30.0

## When a write last landed for each book, so a feed listed before it is known to be stale.
static var _written_at := {}

## Holds every keeper with a write waiting, so a freed book's last page still lands.
static var _alive: Array[BookServerProgress] = []

var tag := "BookServer"
var what := "book"
var page_count := 0
var delay := DELAY
var retry := RETRY
## What the server holds, as far as this device knows.
var confirmed := NONE
var writes := 0

## (value: int) -> {ok, code, error}, awaited.
var _write: Callable
var _pending := NONE
var _has_pending := false
var _busy := false
var _in_flight := NONE
var _closed := false
var _failures := 0
var _timer := 0


func _init(write: Callable, log_tag: String, label: String, pages: int, server_value: int) -> void:
	_write = write
	tag = log_tag
	what = label
	page_count = pages
	confirmed = server_value


## A value the server already holds cancels a waiting write.
func note(value: int) -> void:
	if _closed:
		return
	_pending = value
	_has_pending = value != confirmed
	if _has_pending:
		_arm(delay)
	else:
		_timer += 1
		_let_go()


func is_busy() -> bool:
	return _has_pending or _busy


func latest() -> int:
	if _has_pending:
		return _pending
	return _in_flight if _busy else confirmed


## A waiting page is written now, and nothing is retried.
func close() -> void:
	if _closed:
		return
	_closed = true
	_timer += 1
	if _has_pending and not _busy:
		_send()
	else:
		_let_go()


static func written_msec(log_tag: String, label: String) -> int:
	return int(_written_at.get("%s|%s" % [log_tag, label], 0))


func describe(value: int) -> String:
	if value == NONE:
		return "at the cover"
	if page_count > 0 and value >= page_count:
		return "read to the end"
	return "page %d of %d" % [value + 1, page_count]


func _arm(seconds: float) -> void:
	if not _alive.has(self):
		_alive.append(self)
	_timer += 1
	var ticket := _timer
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	tree.create_timer(seconds).timeout.connect(func() -> void:
		if ticket == _timer:
			_send())


func _send() -> void:
	if _busy:
		return
	if not _has_pending or _pending == confirmed:
		_has_pending = false
		_let_go()
		return
	var value := _pending
	_has_pending = false
	_busy = true
	_in_flight = value
	if not _alive.has(self):
		_alive.append(self)
	var res: Dictionary = await _write.call(value)
	_busy = false
	var code := int(res.get("code", 0))
	if bool(res.get("ok", false)):
		confirmed = value
		writes += 1
		_written_at["%s|%s" % [tag, what]] = Time.get_ticks_msec()
		var after := " after %d failed write%s" % [_failures, "" if _failures == 1 else "s"] if _failures > 0 else ""
		print("[%s] %s: read progress written, %s (HTTP %d)%s" % [tag, what, describe(value), code, after])
		_failures = 0
		if _has_pending and not _closed:
			_arm(delay)
		elif _has_pending:
			_send()
		else:
			_let_go()
		return
	_failures += 1
	if _closed:
		print("[%s] %s: read progress not written as the book closed, %s: %s" % [tag, what,
			describe(value), failure_text(res)])
		_let_go()
		return
	if _failures == 1:
		print("[%s] %s: read progress not written, %s: %s. Reading goes on, and the page is tried again after the next turn or in %s s"
			% [tag, what, describe(value), failure_text(res), str(retry)])
	if not _has_pending:
		_pending = value
		_has_pending = true
	_arm(retry)


static func failure_text(res: Dictionary) -> String:
	var code := int(res.get("code", 0))
	var error := str(res.get("error", "no reply"))
	if code <= 0:
		return error
	return "HTTP %d" % code if error == "HTTP %d" % code else "HTTP %d, %s" % [code, error]


func _let_go() -> void:
	if not _has_pending and not _busy:
		_alive.erase(self)


## Picks where a restored book opens. Each argument is a spread: the room's saved one,
## the server value the room last confirmed (`base`), and the server's current one.
## The server wins whenever it moved since `base`, even when the room moved too.
## The room wins only when the server did not move, and its page is then written.
static func reconcile(room: Variant, base: Variant, server: Variant) -> String:
	if room == server:
		return "agree"
	if server == base:
		return "room"
	return "server"
