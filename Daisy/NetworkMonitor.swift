// SPDX-License-Identifier: AGPL-3.0-only
// Copyright © 2026 Egor Sazanov, addicted. Additional terms: NOTICE.md
//
//  NetworkMonitor.swift
//  Daisy
//
//  Lightweight reachability wrapper (NWPathMonitor). Its one job today:
//  let the model engines register a one-shot "retry when the network
//  comes back" action, so a model download that failed because the Mac
//  was offline (e.g. right after a restart, before Wi-Fi reconnects)
//  finishes on its own instead of leaving the user stuck at a spinner /
//  a dead "model failed to load". And the path's kind, for the launch
//  download on a fresh install (`LaunchModelDownload`): Low Data Mode
//  holds it back.
//

import AppKit
import Foundation
import Network
import Observation

/// What the current network path is, as far as a download cares.
nonisolated struct NetworkPathKind: Equatable, Sendable {
    /// Connected (`NWPath.Status.satisfied`).
    var isSatisfied: Bool
    /// Low Data Mode is on for this network.
    var isConstrained: Bool
    /// A personal hotspot or cellular — metered, though not marked so by the person.
    var isExpensive: Bool
}

@MainActor
@Observable
final class NetworkMonitor {
    static let shared = NetworkMonitor()

    /// Best-effort current reachability. Starts optimistic (true) until
    /// the first path update lands.
    private(set) var isOnline: Bool = true
    /// The last path NWPathMonitor reported; nil until the first update.
    private(set) var path: NetworkPathKind?

    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let queue = DispatchQueue(label: "app.essazanov.Daisy.NetworkMonitor")
    /// One-shot actions to run on the next offline→online transition,
    /// keyed so repeated failures (e.g. a retry loop) don't stack.
    @ObservationIgnored private var reconnectActions: [String: () -> Void] = [:]
    /// Callers of `currentPath()` that came before the first update.
    @ObservationIgnored private var pathWaiters: [CheckedContinuation<NetworkPathKind, Never>] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let kind = NetworkPathKind(isSatisfied: path.status == .satisfied,
                                       isConstrained: path.isConstrained,
                                       isExpensive: path.isExpensive)
            // Bind to an immutable `self` before hopping actors — a weak
            // capture is a mutable var, which Swift 6 rejects inside the
            // concurrently-executing Task closure.
            guard let self else { return }
            Task { @MainActor in self.update(kind) }
        }
        monitor.start(queue: queue)
    }

    /// The path as NWPathMonitor reports it — after its first update, which
    /// comes moments after the start: `isOnline` is optimistic until then,
    /// and Low Data Mode unknown.
    func currentPath() async -> NetworkPathKind {
        if let path { return path }
        return await withCheckedContinuation { pathWaiters.append($0) }
    }

    /// The path is up as NWPathMonitor last said — the one meaning of
    /// «online» the model downloads use (`ResumableFetch`, policy 1).
    var pathIsUp: Bool { path?.isSatisfied ?? isOnline }

    /// Posted when the path changes after the first report.
    static let pathChanged = Notification.Name("app.essazanov.Daisy.NetworkMonitor.pathChanged")

    private func update(_ kind: NetworkPathKind) {
        let previous = path
        path = kind
        if let previous, previous != kind {
            NotificationCenter.default.post(name: Self.pathChanged, object: nil)
        }
        let waiters = pathWaiters
        pathWaiters.removeAll()
        for waiter in waiters { waiter.resume(returning: kind) }
        let online = kind.isSatisfied
        let wasOffline = !isOnline
        isOnline = online
        guard online, wasOffline else { return }
        let actions = reconnectActions
        reconnectActions.removeAll()
        for (_, action) in actions { action() }
    }

    /// Run `action` once, the next time connectivity returns. If the
    /// network already looks up (the failure was likely transient), retry
    /// after a short delay instead. Re-registering the same `id` replaces
    /// the pending action rather than stacking.
    func runWhenOnline(id: String, _ action: @escaping () -> Void) {
        reconnectActions[id] = action
        if isOnline {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(5))
                if let pending = reconnectActions.removeValue(forKey: id) { pending() }
            }
        }
    }

    /// Heuristic: does this error look like "we're offline" (vs a real
    /// server/parse failure)? Used to decide whether to schedule a
    /// reconnect-retry.
    nonisolated static func isOfflineError(_ error: Error) -> Bool {
        // Deliberately NOT .timedOut — a timeout while genuinely online
        // shouldn't kick off a reconnect-retry loop; only true "no network".
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost,
                 .cannotConnectToHost, .cannotFindHost:
                return true
            default:
                break
            }
        }
        let d = error.localizedDescription.lowercased()
        return d.contains("offline") || d.contains("internet connection")
    }
}

/// The bounded automatic retry after both model hosts failed with the path
/// up (`MacModelHosting.Failure.serversUnreachable`, ResumableFetch policy
/// 5): 5 s, 15 s, 60 s, then once a minute, for no more than `window` (10
/// minutes) of wall time counted from the first failure, however long each
/// try takes; and once more on the next path change and on app activation.
/// One chain per id: a failure inside a running chain doesn't start another.
/// Stopped by `cancel` — the person's «Stop», a removed model — and each
/// action checks that its model is still wanted (`action(wanted:ready:load:)`).
@MainActor
final class ModelServerRetry {
    static let shared = ModelServerRetry()

    /// The wait before try number `index` (from 0).
    nonisolated static func delay(at index: Int) -> TimeInterval {
        index < 3 ? [5, 15, 60][index] : 60
    }

    /// The waits alone, if the tries took no time, within `window`.
    nonisolated static func delays(window: TimeInterval = 600) -> [TimeInterval] {
        var result: [TimeInterval] = []
        var total: TimeInterval = 0
        while total + delay(at: result.count) <= window {
            total += delay(at: result.count)
            result.append(delay(at: result.count))
        }
        return result
    }

    /// A retry action: nothing (and done) when the model is no longer
    /// wanted — another engine chosen, removed, Stop pressed — or is ready
    /// already; otherwise the load, and whether it worked.
    nonisolated static func action(wanted: @escaping @MainActor () -> Bool,
                                   ready: @escaping @MainActor () -> Bool,
                                   load: @escaping @MainActor () async -> Void) -> @MainActor () async -> Bool {
        {
            guard wanted(), !ready() else { return true }
            await load()
            return ready()
        }
    }

    private let sleep: (TimeInterval) async throws -> Void
    private let now: () -> Date
    private let window: TimeInterval
    /// What to try, until it worked: kept after a chain ends, for the next
    /// path change or activation.
    private var actions: [String: () async -> Bool] = [:]
    private var chains: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    private var observers: [NSObjectProtocol] = []

    init(window: TimeInterval = 600,
         sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) },
         now: @escaping () -> Date = { Date() },
         observe: Bool = true) {
        self.window = window
        self.sleep = sleep
        self.now = now
        guard observe else { return }
        let center = NotificationCenter.default
        for name in [NetworkMonitor.pathChanged, NSApplication.didBecomeActiveNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tryAllOnce() }
            })
        }
    }

    /// Starts the chain for `id`, unless one is running. `action` returns
    /// true once it worked, or is no longer wanted.
    func schedule(_ id: String, _ action: @escaping () async -> Bool) {
        actions[id] = action
        guard chains[id] == nil else { return }
        let token = UUID()
        let started = now()
        let task = Task { [weak self] in
            var index = 0
            while let self, !Task.isCancelled {
                let wait = Self.delay(at: index)
                guard self.now().timeIntervalSince(started) + wait <= self.window else { break }
                do { try await self.sleep(wait) } catch { break }
                guard !Task.isCancelled, let action = self.actions[id] else { break }
                if await action() {
                    if self.chains[id]?.token == token { self.actions[id] = nil }
                    break
                }
                index += 1
            }
            if self?.chains[id]?.token == token { self?.chains[id] = nil }
        }
        chains[id] = (token, task)
    }

    /// Ends the chain and forgets the action: Stop, a removed model, or a
    /// model that's no longer wanted.
    func cancel(_ id: String) {
        actions[id] = nil
        chains[id]?.task.cancel()
        chains[id] = nil
    }

    var isRunning: Bool { !chains.isEmpty }
    func isRunning(_ id: String) -> Bool { chains[id] != nil }
    func isPending(_ id: String) -> Bool { actions[id] != nil }

    /// A path change or an activation: one try for each waiting action
    /// whose chain has ended (a running chain tries soon by itself).
    func tryAllOnce() {
        for (id, action) in actions where chains[id] == nil {
            let token = UUID()
            let task = Task { [weak self] in
                if await action(), self?.chains[id]?.token == token { self?.actions[id] = nil }
                if self?.chains[id]?.token == token { self?.chains[id] = nil }
            }
            chains[id] = (token, task)
        }
    }
}
