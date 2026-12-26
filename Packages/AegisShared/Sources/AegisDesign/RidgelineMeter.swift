import Foundation

/// What Ridgeline costs, measured where the work is done: the CPU time of
/// each frame the renderer builds and encodes, the GPU time of each frame
/// (from the command buffer's own start and end), and the CPU time of each
/// spectrum the listener works out. Recording is a few additions under an
/// uncontended lock; nothing is allocated.
///
/// `take()` returns what was recorded since the last call, so a reader that
/// calls it once a second gets per-second figures. `onFrame` and
/// `onAnalysis`, when set, are told of every measurement as well (the app
/// feeds them to its metrics); they run on whatever thread measured, the
/// GPU's completion thread included.
public final class RidgelineMeter: @unchecked Sendable {
    public struct Reading: Equatable, Sendable {
        /// Seconds the reading covers.
        public var seconds: Double = 0
        public var frames = 0
        /// Total CPU milliseconds the frames took to build and encode.
        public var frameMs: Double = 0
        /// Frames whose GPU time came back, and their total milliseconds.
        public var gpuFrames = 0
        public var gpuMs: Double = 0
        public var spectra = 0
        /// Total CPU milliseconds the spectra took.
        public var analysisMs: Double = 0

        public init() {}

        public var framesPerSecond: Double { seconds > 0 ? Double(frames) / seconds : 0 }
        /// Share of one core, in percent.
        public var frameCPUPercent: Double { seconds > 0 ? frameMs / seconds / 10 : 0 }
        public var analysisCPUPercent: Double { seconds > 0 ? analysisMs / seconds / 10 : 0 }
        /// Share of the GPU's time, in percent.
        public var gpuPercent: Double { seconds > 0 ? gpuMs / seconds / 10 : 0 }
        public var gpuMsPerFrame: Double { gpuFrames > 0 ? gpuMs / Double(gpuFrames) : 0 }
        public var frameMsPerFrame: Double { frames > 0 ? frameMs / Double(frames) : 0 }
    }

    public var onFrame: (@Sendable (_ cpuMs: Double) -> Void)?
    public var onGPU: (@Sendable (_ gpuMs: Double) -> Void)?
    public var onAnalysis: (@Sendable (_ cpuMs: Double) -> Void)?

    private let lock = NSLock()
    private var reading = Reading()
    private var since: UInt64

    public init() {
        since = DispatchTime.now().uptimeNanoseconds
    }

    public func frame(cpuMs: Double) {
        lock.lock()
        reading.frames += 1
        reading.frameMs += cpuMs
        lock.unlock()
        onFrame?(cpuMs)
    }

    public func gpu(ms: Double) {
        guard ms >= 0, ms.isFinite else { return }
        lock.lock()
        reading.gpuFrames += 1
        reading.gpuMs += ms
        lock.unlock()
        onGPU?(ms)
    }

    public func analysis(cpuMs: Double) {
        lock.lock()
        reading.spectra += 1
        reading.analysisMs += cpuMs
        lock.unlock()
        onAnalysis?(cpuMs)
    }

    /// What was recorded since the last call (or since the meter was made),
    /// and starts again.
    public func take(now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Reading {
        lock.lock()
        defer { lock.unlock() }
        var out = reading
        out.seconds = now > since ? Double(now - since) / 1e9 : 0
        reading = Reading()
        since = now
        return out
    }

    /// Milliseconds of CPU time this thread has used: what a piece of work
    /// cost the CPU, without the time it spent waiting.
    public static func threadCPUMs() -> Double {
        var t = timespec()
        clock_gettime(CLOCK_THREAD_CPUTIME_ID, &t)
        return Double(t.tv_sec) * 1000 + Double(t.tv_nsec) / 1e6
    }

    /// Milliseconds of CPU time the whole process has used, every thread.
    public static func processCPUMs() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func ms(_ t: timeval) -> Double { Double(t.tv_sec) * 1000 + Double(t.tv_usec) / 1000 }
        return ms(usage.ru_utime) + ms(usage.ru_stime)
    }
}
