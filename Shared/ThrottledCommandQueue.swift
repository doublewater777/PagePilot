import Foundation

final class ThrottledCommandQueue {
    typealias SendHandler = (PageCommand, @escaping () -> Void) -> Void

    private let interval: TimeInterval
    private let sendHandler: SendHandler
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Bool>()

    private var lastDispatchTime: Date?
    private var lastCompletionTime: Date?
    private var queuedCommand: PageCommand?
    private var dispatchWorkItem: DispatchWorkItem?
    private var isCommandInFlight = false

    init(interval: TimeInterval = 0.2, queue: DispatchQueue = .main, sendHandler: @escaping SendHandler) {
        self.interval = interval
        self.queue = queue
        self.sendHandler = sendHandler
        queue.setSpecific(key: queueKey, value: true)
    }

    func enqueue(_ command: PageCommand) {
        queuedCommand = command
        dispatchNextIfNeeded()
    }

    private func dispatchNextIfNeeded() {
        guard let command = queuedCommand, !isCommandInFlight else { return }
        let now = Date()
        let earliest = max((lastDispatchTime ?? .distantPast).addingTimeInterval(interval), lastCompletionTime ?? .distantPast)
        if now >= earliest {
            dispatchWorkItem?.cancel()
            dispatchWorkItem = nil
            queuedCommand = nil
            send(command)
        } else if dispatchWorkItem == nil {
            let item = DispatchWorkItem { [weak self] in
                self?.dispatchWorkItem = nil
                self?.dispatchNextIfNeeded()
            }
            dispatchWorkItem = item
            queue.asyncAfter(deadline: .now() + earliest.timeIntervalSince(now), execute: item)
        }
    }

    private func send(_ command: PageCommand) {
        lastDispatchTime = Date()
        isCommandInFlight = true
        sendHandler(command) { [weak self] in
            guard let self else { return }
            if DispatchQueue.getSpecific(key: self.queueKey) != nil {
                self.handleCompletion()
            } else {
                self.queue.async { self.handleCompletion() }
            }
        }
    }

    private func handleCompletion() {
        lastCompletionTime = Date()
        isCommandInFlight = false
        dispatchNextIfNeeded()
    }
}
