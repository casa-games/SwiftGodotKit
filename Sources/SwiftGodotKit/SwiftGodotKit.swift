//
//  Embed.swift
//  SwiftGodotKit
//
//  Created by Miguel de Icaza on 4/1/23.
//
import Foundation
import SwiftGodot
import libgodot
import QuartzCore
import os

@MainActor public var initHookCb: ((ExtensionInitializationLevel) -> ())?
@MainActor public var deinitHookCb: ((ExtensionInitializationLevel) -> ())?

let logger = Logger(subsystem: "io.github.migueldeicaza.swiftgodotkit", category: "general")

// Courtesy of GPT-4
func withUnsafePtr (strings: [String], callback: (UnsafeMutablePointer<UnsafeMutablePointer<Int8>?>?)->()) {
    let cStrings: [UnsafeMutablePointer<Int8>?] = strings.map { string in
        // Convert Swift string to a C string (null-terminated)
        return strdup(string)
    }

    // Allocate memory for the array of C string pointers
    let cStringArray = UnsafeMutablePointer<UnsafeMutablePointer<Int8>?>.allocate(capacity: cStrings.count + 1)
    cStringArray.initialize(from: cStrings, count: cStrings.count)

    // Add a null pointer at the end of the array to indicate its end
    cStringArray[cStrings.count] = nil

    callback (cStringArray)
    
    for i in 0..<strings.count {
        free(cStringArray[i])
    }
    cStringArray.deallocate()
}

@MainActor
extension GodotInstance {
    static func create(args: [String]) -> GodotInstance? {
        // The engine only allows one instance. A rejected second startup
        // must never clear the first instance's method handles.
        guard SurfaceCalls.active == nil else { return nil }
        var instance: UnsafeMutableRawPointer? = nil
        let argsWithCmd = [ Bundle.main.executablePath ?? "" ] + args
        withUnsafePtr(strings: argsWithCmd, callback: { cstr in
            instance = libgodot.libgodot_create_godot_instance(Int32(argsWithCmd.count), cstr, { godotGetProcAddr, libraryPtr, extensionInit in
                guard let godotGetProcAddr, let libraryPtr, let extensionInit else {
                    return 0
                }

                guard MainActor.assumeIsolated({
                    SurfaceCalls.active = SurfaceCalls(load: godotGetProcAddr)
                    return SurfaceCalls.active != nil
                }) else { return 0 }
                initializeSwiftModule(
                    unsafeBitCast(godotGetProcAddr, to: OpaquePointer.self),
                    unsafeBitCast(libraryPtr, to: OpaquePointer.self),
                    extensionInit,
                    initHook: { level in
                        MainActor.assumeIsolated {
                            initHookCb?(level)
                            SwiftGodotHostBridge.initialize(at: level)
                        }
                    },
                    deInitHook: { level in
                        MainActor.assumeIsolated {
                            deinitHookCb?(level)
                            SwiftGodotHostBridge.deinitialize(at: level)
                        }
                    },
                    minimumInitializationLevel: .core
                )
                return 1
            })
        })
        if let instance {
            if let engine: GodotInstance = getOrInitSwiftObject(nativeHandle: instance, ownership: .borrowed) {
                return engine
            }
            // Native startup succeeded, so a failed Swift wrapper still owns a live engine.
            libgodot.libgodot_destroy_godot_instance(instance)
        }
        SurfaceCalls.active = nil
        return nil
    }
    
    static func destroy(instance: GodotInstance) {
        guard SurfaceCalls.active != nil else { return }
        defer { SurfaceCalls.active = nil }
        libgodot.libgodot_destroy_godot_instance(UnsafeMutableRawPointer(mutating: instance.handle))
    }
}
