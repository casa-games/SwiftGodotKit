import Metal

// Exercise Metal independently of the Godot renderer selected by the host.
enum ProbeError: Error {
    case unavailable, badReadback
}

let count = 4096
guard let device = MTLCreateSystemDefaultDevice(),
      let queue = device.makeCommandQueue(),
      let buffer = device.makeBuffer(length: count, options: .storageModeShared),
      let command = queue.makeCommandBuffer(),
      let blit = command.makeBlitCommandEncoder() else {
    throw ProbeError.unavailable
}
blit.fill(buffer: buffer, range: 0..<count, value: 53)
blit.endEncoding()
command.commit()
command.waitUntilCompleted()
let bytes = UnsafeBufferPointer(start: buffer.contents().assumingMemoryBound(to: UInt8.self), count: count)
guard command.status == .completed, bytes.allSatisfy({ $0 == 53 }) else {
    throw ProbeError.badReadback
}
print("Metal simulator readback passed for \(count) bytes.")
