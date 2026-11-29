import CoreFoundation
import os

final class StepSignposts {
    enum Mark {
        case begin, firstPixel, fullDetail, end, skipped
    }

    private struct Current {
        let serial: Int
        let id: OSSignpostID
        let interval: OSSignpostIntervalState
        var pixel = false
        var detail = false
        var ended = false
    }

    private static let signposter = OSSignposter(subsystem: "com.writronic.maclens", category: "viewer")

    var tap: ((Mark) -> Void)?
    private var current: Current?
    private var serial = 0

    func begin() {
        end()
        guard tap != nil || Self.signposter.isEnabled else {
            current = nil
            return
        }
        serial += 1
        let id = Self.signposter.makeSignpostID()
        current = Current(serial: serial, id: id, interval: Self.signposter.beginInterval("Step", id: id))
        tap?(.begin)
    }

    func shown(complete: Bool) {
        guard let step = current else { return }
        if !step.pixel {
            current?.pixel = true
            Self.signposter.emitEvent("FirstPixel", id: step.id)
            tap?(.firstPixel)
            endAtNextWait(step.serial)
        }
        if complete, !step.detail {
            current?.detail = true
            Self.signposter.emitEvent("FullDetail", id: step.id)
            tap?(.fullDetail)
        }
    }

    private func end() {
        guard let step = current, !step.ended else { return }
        current?.ended = true
        if step.pixel {
            Self.signposter.endInterval("Step", step.interval, "shown")
            tap?(.end)
        } else {
            Self.signposter.endInterval("Step", step.interval, "skipped")
            tap?(.skipped)
        }
    }

    private func endAtNextWait(_ serial: Int) {
        let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { [weak self] _, _ in
            MainActor.assumeIsolated {
                if self?.current?.serial == serial { self?.end() }
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
