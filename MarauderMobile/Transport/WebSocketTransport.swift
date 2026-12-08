//
//  WebSocketTransport.swift
//  Network path: a bridge (ESP32-S3 over USB-Ethernet / Wi-Fi, or the Mac
//  rf-bridge) that multiplexes the same console lines over WebSocket.
//

import Foundation

@MainActor
final class WebSocketTransport: LinkTransport {
    let kind: LinkKind = .bridge

    var onLine: ((String, LinkChannel) -> Void)?
    var onStatus: ((LinkStatus) -> Void)?

    private(set) var isConnected = false
    private(set) var peerDescription: String

    private var task: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?
    private let url: URL

    init(url: URL) {
        self.url = url
        self.peerDescription = url.host ?? url.absoluteString
    }

    func connect() async {
        disconnect()
        onStatus?(.connecting)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 8
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config)
        let socket = session.webSocketTask(with: url)
        socket.resume()
        task = socket

        do {
            try await socket.send(.string("{\"hello\":\"marauder-ios\",\"v\":1}"))
        } catch {
            onStatus?(.failed("Bridge unreachable"))
            return
        }

        isConnected = true
        peerDescription = url.host.map { "\($0) · Network" } ?? url.absoluteString
        onStatus?(.ready)

        receiveTask = Task { @MainActor [weak self] in
            await self?.receiveLoop(socket)
        }
        pingTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                guard let self, let socket = self.task else { return }
                socket.sendPing { error in
                    if error != nil {
                        Task { @MainActor in self.isConnected = false }
                    }
                }
            }
        }
    }

    private func receiveLoop(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await socket.receive()
                let text: String
                switch message {
                case .string(let s): text = s
                case .data(let d): text = String(decoding: d, as: UTF8.self)
                @unknown default: continue
                }
                for (line, channel) in Self.lines(from: text) { onLine?(line, channel) }
            } catch {
                guard !Task.isCancelled else { return }
                isConnected = false
                onStatus?(.failed("Bridge dropped"))
                return
            }
        }
    }

    /// Messages are either a JSON envelope from rf-bridge or bare response lines.
    private static func lines(from text: String) -> [(String, LinkChannel)] {
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: String],
           let body = obj["text"] {
            let channel: LinkChannel = obj["op"] == "lan" ? .lan : .marauder
            return [(body, channel)]
        }
        return text.split(whereSeparator: \.isNewline)
            .map { ($0.trimmingCharacters(in: .whitespaces), LinkChannel.marauder) }
            .filter { !$0.0.isEmpty }
    }

    private static func jsonEscape(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s]))
        let json = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(json.dropFirst().dropLast())
    }

    func disconnect() {
        receiveTask?.cancel(); receiveTask = nil
        pingTask?.cancel(); pingTask = nil
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        isConnected = false
    }

    func write(_ line: String, channel: LinkChannel) {
        guard let task else { return }
        let payload: String
        if channel == .lan {
            payload = "{\"op\":\"lan\",\"text\":\(Self.jsonEscape(line))}"
        } else {
            payload = line
        }
        task.send(.string(payload)) { error in
            if error != nil { Task { @MainActor in self.isConnected = false } }
        }
    }
}
