import Foundation
#if os(Linux)
import Glibc
#else
import Darwin
#endif

// The two News drawing collaborators are stand-ins. The queue, its lock, its
// deduplication and its main-thread delivery all come from the product file.
final class NewsPostRowPayload {}
final class NewsPostRowItem {
    let hasPayload = false
    private let record: (CGFloat) -> Void
    init(_ record: @escaping (CGFloat) -> Void) { self.record = record }
    func makePayload(width: CGFloat) -> NewsPostRowPayload {
        record(width)
        return NewsPostRowPayload()
    }
}
final class Log {
    private let lock = NSLock()
    private var values: [Int] = []
    func append(_ value: Int) { lock.lock(); defer { lock.unlock() }; values.append(value) }
    func snapshot() -> [Int] { lock.lock(); defer { lock.unlock() }; return values }
}
func wait(_ gate: DispatchSemaphore, _ whereAt: String) {
    if gate.wait(timeout: .now() + 10) != .success {
        print("HARNESS TIMEOUT at \(whereAt) (neither a pass nor the expected regression)")
        exit(2)
    }
}
func runCase(_ requested: Int) -> [Int] {
    // Main stays here while the serial worker builds, so *no* delayed delivery
    // can nondeterministically remove a built key. A sentinel follows the real
    // requests: seeing it means the worker has considered both duplicates.
    precondition(Thread.isMainThread)
    let queue = NewsPayloadPrefetcher(label: "resize-probe")
    let started = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    let sentinel = DispatchSemaphore(value: 0), log = Log()
    let row = NewsPostRowItem { width in
        log.append(Int(width))
        if log.snapshot().count == 1 { started.signal(); wait(release, "first width release") }
    }
    let end = NewsPostRowItem { _ in sentinel.signal() }
    queue.request([.init(key: 1, item: row, width: 320)])
    wait(started, "first width start")
    let next = NewsPayloadPrefetcher.Job(key: 1, item: row, width: CGFloat(requested))
    queue.request([next, next, .init(key: 2, item: end, width: 50)])
    release.signal()
    wait(sentinel, "sentinel after latest-width jobs")
    return withExtendedLifetime(queue) { log.snapshot() }
}
let same = runCase(320), resized = runCase(640)
print("same width 320 -> 320: built \(same)")
print("resize 320 -> 640: built \(resized)")
guard same == [320] else { print("FAIL: equal-width request did not coalesce"); exit(2) }
guard resized == [320, 640] else { print("FAIL: latest width was lost before main delivery"); exit(1) }
print("PASS: newest width built once without an extra request")
