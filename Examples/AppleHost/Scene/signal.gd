extends Node2D

signal received(value: String)
signal resumed

var count := 0
var pulse := 0.0
var origin := Vector2.ZERO
var contact := -1
var lost_focus := false

func _ready() -> void:
    get_viewport().size_changed.connect(queue_redraw)
    set_process(false)

# The host calls this after subscribing, and again for its native reset button.
func reset_signal() -> void:
    count = 0
    contact = -1
    _publish()

func _notification(what: int) -> void:
    if what == NOTIFICATION_APPLICATION_FOCUS_OUT:
        contact = -1
        lost_focus = true
    elif what == NOTIFICATION_APPLICATION_FOCUS_IN and lost_focus:
        lost_focus = false
        queue_redraw()
        RenderingServer.frame_post_draw.connect(_frame_restored, CONNECT_ONE_SHOT)

func _frame_restored() -> void:
    resumed.emit()

func _input(event: InputEvent) -> void:
    if event is InputEventScreenTouch:
        if event.pressed and contact == -1:
            contact = event.index
            origin = event.position
        elif not event.pressed and event.index == contact:
            contact = -1
            if not event.canceled and event.position.distance_to(origin) < 18.0:
                count += 1
                _publish()

func _publish() -> void:
    received.emit(str(count))
    pulse = 1.0
    set_process(true)

func _process(delta: float) -> void:
    pulse = maxf(0.0, pulse - 1.4 * delta)
    queue_redraw()
    if pulse <= 0.0:
        set_process(false)

func _draw() -> void:
    var center := get_viewport_rect().size * 0.5
    var scale_unit := minf(center.x, center.y) / 210.0
    draw_set_transform(center, 0, Vector2.ONE * scale_unit)
    var accent := Color.from_hsv(fposmod(0.46 + count * 0.121, 1.0), 0.60, 1.0)
    var stars := RandomNumberGenerator.new()
    stars.seed = 42
    for i in 145:
        var p := Vector2(stars.randf_range(-230,230), stars.randf_range(-510,510))
        draw_circle(p, stars.randf_range(0.5,1.6), Color(0.6,0.8,1.0,stars.randf_range(0.2,0.9)), true, -1, true)
    for r in range(172, 28, -4):
        draw_circle(Vector2.ZERO, r, Color(accent, 0.008))
    for r: int in [88, 122, 158]:
        draw_arc(Vector2.ZERO, r, 0, TAU, 160, Color(accent, 0.30), 1.1, true)
        var point := Vector2.from_angle(r * 1.4 + count * 0.6) * r
        draw_circle(point, 9, Color(accent, 0.16), true, -1, true)
        draw_circle(point, 4.5, accent, true, -1, true)
    draw_arc(Vector2.ZERO, 64 + 110 * (1.0 - pulse), 0, TAU, 140, Color(accent, pulse), 2, true)
    draw_circle(Vector2.ZERO, 54, accent, true, -1, true)
    draw_circle(Vector2(-9,-11), 35, accent.lightened(0.28), true, -1, true)
    draw_arc(Vector2.ZERO, 62, 0, TAU, 128, Color.WHITE, 1.5, true)
