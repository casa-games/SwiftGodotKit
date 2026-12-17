extends Node

# Use ClassDB to exercise the extension's CreateInstance3 callback. The scene
# owns the bridge only during this iteration. No native ID may outlive free().
func _ready() -> void:
    for index in range(3):
        var bridge = ClassDB.instantiate("SwiftGodotHostBridge")
        add_child(bridge)
        var native_id = bridge.get_instance_id()
        assert(instance_from_id(native_id) == bridge)
        assert(bridge.has_signal("messageFromHost"))
        bridge.emitMessageToHost({"iteration": index})
        bridge.free()
        assert(not is_instance_id_valid(native_id))
    print("Audit: three native bridge lifetimes completed")
