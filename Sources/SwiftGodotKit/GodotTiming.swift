import Darwin
import QuartzCore

/// Timing of one attempted startup step. Times are Core Animation seconds.
public struct GodotStartupTiming: Sendable {
    public enum Phase: String, Sendable {
        case prepare, createInstance, bindSurface, startInstance
    }

    public let phase: Phase
    public let startTime: Double
    public let endTime: Double
    public let cpuMS: Double
    public var durationMS: Double { (endTime - startTime) * 1_000 }
}

/// One main-thread engine tick. Wall times include blocking inside native calls.
/// CPU times exclude other threads. Neither measures GPU completion or presentation.
public struct GodotFrameTiming: Sendable {
    /// The display link's frame time and next render target in Core Animation seconds.
    public let timestamp: Double
    public let targetTimestamp: Double
    /// Actual host work in the same time base, excluding the timing callback.
    public let startTime: Double
    public let endTime: Double
    public let beginRenderingMS: Double
    public let iterationMS: Double
    public let iterationCPUMS: Double
    public let endRenderingMS: Double
    public let bridgeMS: Double
    public let cpuMS: Double
    public var durationMS: Double { (endTime - startTime) * 1_000 }
}

private struct TimingStamp {
    let time = CACurrentMediaTime()
    let cpu = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)

    func cpuMS(since start: Self) -> Double {
        guard start.cpu > 0, cpu >= start.cpu else { return 0 }
        return Double(cpu - start.cpu) / 1_000_000
    }
}

extension GodotApp {
    func measureStartup<T>(_ phase: GodotStartupTiming.Phase, _ work: () -> T) -> T {
        guard let onStartupTiming else { return work() }
        let start = TimingStamp()
        let result = work()
        let end = TimingStamp()
        onStartupTiming(GodotStartupTiming(
            phase: phase, startTime: start.time, endTime: end.time, cpuMS: end.cpuMS(since: start)
        ))
        return result
    }

    #if os(iOS)
    func runFrame(
        _ link: CADisplayLink,
        beginRendering: () -> Void,
        iteration: () -> Void,
        endRendering: () -> Void,
        bridge: () -> Void
    ) {
        guard let onFrameTiming else {
            beginRendering()
            iteration()
            endRendering()
            bridge()
            return
        }

        let timestamp = link.timestamp
        let target = link.targetTimestamp
        let start = TimingStamp()
        beginRendering()
        let iterationStart = TimingStamp()
        iteration()
        let iterationEnd = TimingStamp()
        endRendering()
        let bridgeStart = CACurrentMediaTime()
        bridge()
        let end = TimingStamp()
        onFrameTiming(GodotFrameTiming(
            timestamp: timestamp, targetTimestamp: target,
            startTime: start.time, endTime: end.time,
            beginRenderingMS: (iterationStart.time - start.time) * 1_000,
            iterationMS: (iterationEnd.time - iterationStart.time) * 1_000,
            iterationCPUMS: iterationEnd.cpuMS(since: iterationStart),
            endRenderingMS: (bridgeStart - iterationEnd.time) * 1_000,
            bridgeMS: (end.time - bridgeStart) * 1_000,
            cpuMS: end.cpuMS(since: start)
        ))
    }
    #endif
}
