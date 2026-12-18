// ScanTransfer.swift
// "Send to Mac": moves a scan from the iPhone straight to the Mac over the local network,
// with no cloud service and no files to find afterwards.
//
// How it works, in plain terms:
// - The Mac ADVERTISES itself using Bonjour, Apple's way for devices on the same network to
//   find each other by name (it is how printers and AirPlay speakers show up by themselves).
// - The iPhone BROWSES for Macs advertising Mapper's service, and the user picks one.
// - The phone opens a connection, sends the scan file's bytes, and says "that's everything".
//   The Mac answers "OK" so the phone knows it arrived, and both sides hang up.
//
// This file is the shared plumbing (Apple's Network framework). The screens that use it live in
// the two apps: ScanInbox.swift on the Mac and SendToMacView.swift on the iPhone.

import Foundation
import Network

public enum ScanTransfer {
    /// The Bonjour name of Mapper's service. Both apps must use exactly this, and each app's
    /// Info.plist must list it (NSBonjourServices) or the system refuses to browse or advertise.
    public static let serviceType = "_mapperscan._tcp"
    /// Anything bigger than this is not a scan; the connection is dropped (protects the Mac's memory).
    public static let maximumBytes = 200 * 1024 * 1024
    /// What the Mac sends back once it has the whole scan.
    static let acknowledgement = Data("OK".utf8)

    /// Ordinary TCP (a reliable connection), also allowed over Apple's direct device-to-device Wi-Fi.
    public static var parameters: NWParameters {
        let parameters = NWParameters.tcp
        parameters.includePeerToPeer = true
        return parameters
    }
}

public enum ScanTransferError: Error, LocalizedError {
    case notAcknowledged
    case timedOut
    public var errorDescription: String? {
        switch self {
        case .notAcknowledged: "The Mac did not confirm that it received the scan."
        case .timedOut: "The Mac did not answer in time. Check that Mapper is open on the Mac and both devices are on the same Wi-Fi."
        }
    }
}

// MARK: - Mac side

/// Listens for scans. Create one, call `start`, and `onScan` is called with the bytes of each
/// scan that arrives (on a background queue — hop to the main thread before touching the UI).
public final class ScanReceiver: @unchecked Sendable {
    // `@unchecked Sendable` tells Swift "this class is safe to use from several threads; trust me".
    // It is safe because everything that changes happens on `queue`, one thing at a time.
    private let queue = DispatchQueue(label: "mapper.scan-receiver")
    private var listener: NWListener?
    private var listeningPort: UInt16?
    private let onScan: @Sendable (Data) -> Void

    public init(onScan: @escaping @Sendable (Data) -> Void) {
        self.onScan = onScan
    }

    /// The network port the receiver is listening on, once it is ready (nil before that).
    public var port: UInt16? { queue.sync { listeningPort } }

    /// Starts advertising under `name` (shown on the phone, e.g. "Daniel's MacBook Pro").
    public func start(name: String) throws {
        let listener = try NWListener(using: ScanTransfer.parameters)
        listener.service = NWListener.Service(name: name, type: ScanTransfer.serviceType)
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            if case .ready = state { self?.listeningPort = listener?.port?.rawValue }
        }
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            connection.start(queue: self.queue)
            self.receive(on: connection, soFar: Data())
        }
        queue.sync { self.listener = listener }
        listener.start(queue: queue)
    }

    public func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            listeningPort = nil
        }
    }

    /// Reads the next chunk of bytes. Data arrives in pieces, so this calls itself until the
    /// sender signals the end, then hands over the complete scan and replies "OK".
    private func receive(on connection: NWConnection, soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] chunk, _, isComplete, error in
            guard let self else { return }
            var soFar = soFar
            if let chunk { soFar.append(chunk) }
            if error != nil || soFar.count > ScanTransfer.maximumBytes {
                connection.cancel()
            } else if isComplete {
                self.onScan(soFar)
                connection.send(content: ScanTransfer.acknowledgement, contentContext: .finalMessage, isComplete: true,
                                completion: .contentProcessed { _ in connection.cancel() })
            } else {
                self.receive(on: connection, soFar: soFar)
            }
        }
    }
}

// MARK: - iPhone side

public enum ScanSender {
    /// Sends a scan's bytes to a Mac found by browsing. `completion` is called exactly once, on the
    /// main thread: success when the Mac confirmed it has the scan, otherwise the reason it failed.
    public static func send(_ data: Data, to endpoint: NWEndpoint, timeout: TimeInterval = 20,
                            completion: @escaping @Sendable (Result<Void, Error>) -> Void) {
        let queue = DispatchQueue(label: "mapper.scan-sender")
        let connection = NWConnection(to: endpoint, using: ScanTransfer.parameters)
        let finish = Once(completion)       // several things can end a transfer; only the first one reports

        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                // `.finalMessage` + `isComplete` = "that's everything": the Mac sees the end of the data.
                connection.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
                    if let error { finish(.failure(error)); connection.cancel(); return }
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { reply, _, _, error in
                        if reply == ScanTransfer.acknowledgement { finish(.success(())) }
                        else { finish(.failure(error ?? ScanTransferError.notAcknowledged)) }
                        connection.cancel()
                    }
                })
            case .failed(let error):
                finish(.failure(error)); connection.cancel()
            default:
                break       // still connecting (or waiting for the network): the timeout below covers a hang
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + timeout) {
            finish(.failure(ScanTransferError.timedOut)); connection.cancel()
        }
    }
}

/// Wraps a completion handler so that it runs only the first time it is called, on the main thread.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var completion: (@Sendable (Result<Void, Error>) -> Void)?
    init(_ completion: @escaping @Sendable (Result<Void, Error>) -> Void) { self.completion = completion }

    func callAsFunction(_ result: Result<Void, Error>) {
        lock.lock()
        let completion = self.completion
        self.completion = nil
        lock.unlock()
        if let completion { DispatchQueue.main.async { completion(result) } }
    }
}
