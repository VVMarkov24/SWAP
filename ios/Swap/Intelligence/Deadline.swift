import Foundation
import Synchronization

/// Runs `operation` and returns its value, or nil if it throws, takes longer than `timeout`, or the calling
/// task is cancelled. Unlike a task group, this returns on time even if the operation ignores cancellation.
nonisolated func withDeadline<T: Sendable>(
    _ timeout: Duration,
    _ operation: @escaping @Sendable () async throws -> T
) async -> T? {
    guard timeout > .zero, !Task.isCancelled else { return nil }
    // Clamp before converting so a huge Duration can't overflow; nothing here should wait over an hour.
    let parts = min(timeout, .seconds(3_600)).components
    let seconds = Double(parts.seconds) + Double(parts.attoseconds) / 1e18

    let gate = DeadlineGate<T>()
    return await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            guard gate.install(continuation) else { return }   // already cancelled: resumed with nil
            gate.setWork(Task.detached {
                let value = try? await operation()
                gate.finish(value)
            })
            // A Dispatch timer, not Task.sleep: a cold model load can starve the cooperative pool and delay a sleeping task.
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + seconds) {
                gate.finish(nil)
            }
        }
    } onCancel: {
        gate.finish(nil)
    }
}

/// Resumes the continuation exactly once, from whichever comes first: result, timer or cancellation.
/// Finishing early cancels the work.
private nonisolated final class DeadlineGate<T: Sendable>: Sendable {
    private struct State {
        var continuation: CheckedContinuation<T?, Never>?
        var work: Task<Void, Never>?
        var done = false
    }
    private let state = Mutex(State())

    /// False if the gate already finished (cancelled before install); the continuation is then resumed with nil.
    func install(_ continuation: CheckedContinuation<T?, Never>) -> Bool {
        let alreadyDone = state.withLock { state -> Bool in
            if state.done { return true }
            state.continuation = continuation
            return false
        }
        if alreadyDone { continuation.resume(returning: nil) }
        return !alreadyDone
    }

    func setWork(_ work: Task<Void, Never>) {
        let alreadyDone = state.withLock { state -> Bool in
            if !state.done { state.work = work }
            return state.done
        }
        if alreadyDone { work.cancel() }
    }

    func finish(_ value: T?) {
        let (continuation, work) = state.withLock { state -> (CheckedContinuation<T?, Never>?, Task<Void, Never>?) in
            if state.done { return (nil, nil) }
            state.done = true
            defer { state.continuation = nil; state.work = nil }
            return (state.continuation, state.work)
        }
        work?.cancel()
        continuation?.resume(returning: value)
    }
}
