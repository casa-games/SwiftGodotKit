extends Node

# Three instances per registration exercise both the CreateInstance3 callback
# and repeated class initialization while the same extension stays loaded.
func _ready() -> void:
    var host = ClassDB.instantiate("BridgeAudit")
    add_child(host)
    var count := 0
    for registration in range(1, 101):
        if registration > 1 and not host.reload():
            push_error("Registration %d failed a registry check" % registration)
            return
        for index in range(3):
            # The editor marks classes registered after scene initialization editor-only.
            # Use the actual Kit constructor on subsequent registrations.
            var bridge = ClassDB.instantiate("SwiftGodotHostBridge") if registration == 1 else host.create()
            add_child(bridge)
            var native_id = bridge.get_instance_id()
            assert(instance_from_id(native_id) == bridge)
            var signal_ok = bridge.has_signal("messageFromHost")
            var method_ok = bridge.has_method("emitMessageToHost")
            if not signal_ok or not method_ok:
                push_error("Registration %d signal=%s method=%s" % [registration, signal_ok, method_ok])
                return
            bridge.messageFromHost.connect(func(message: Dictionary):
                # Omit the view ID so the Swift bridge must recover it from the request.
                bridge.emitMessageToHost({"reply": message.sequence})
            )
            count += 1
            if not host.exchange(native_id, count):
                push_error("Round trip %d failed" % count)
                return
            bridge.free()
            assert(not is_instance_id_valid(native_id))
    print("Audit: 100 bridge registrations completed %d round trips" % count)
