import CryptoKit
import Darwin
import Foundation

/// One short RPC exchange over a private Unix socket. The server expects a
/// localhost upgrade, which the system WebSocket client cannot send to a path.
/// No HTTP redirects, extensions, network endpoints or automatic retries.
public final class LocalWebSocket {
    private let socket: Int32
    private let deadline: TimeInterval
    private var buffer = Data()
    private let maximumBytes = 16 * 1024 * 1024

    public init(path: String, timeout: TimeInterval) throws {
        try SocketSecurity.validateParent(for: path)
        try SocketSecurity.validateSocket(at: path)
        deadline = ProcessInfo.processInfo.systemUptime + timeout
        socket = try SocketIO.makeSocket()
        try SocketIO.connect(socket, path: path, timeout: timeout)
        try SocketSecurity.checkPeer(socket)
        let key = withUnsafeBytes(of: UUID().uuid) { Data($0).base64EncodedString() }
        let request = "GET / HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n" +
            "Sec-WebSocket-Version: 13\r\nSec-WebSocket-Key: \(key)\r\n\r\n"
        try SocketIO.write(socket, frame: Data(request.utf8), deadline: deadline)
        let separator = Data("\r\n\r\n".utf8)
        while buffer.range(of: separator) == nil {
            guard buffer.count < 8192 else { throw IPCError.invalidMessage }
            try fill()
        }
        guard let end = buffer.range(of: separator), end.lowerBound <= 8192,
              let header = String(data: buffer[..<end.lowerBound], encoding: .ascii) else { throw IPCError.invalidMessage }
        buffer.removeSubrange(..<end.upperBound)
        let lines = header.components(separatedBy: "\r\n")
        // RFC 6455 uses SHA-1 solely for the upgrade challenge.
        let digest = Insecure.SHA1.hash(data: Data((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").utf8))
        let expected = Data(digest).base64EncodedString()
        guard lines.first?.hasPrefix("HTTP/1.1 101 ") == true,
              lines.contains(where: { $0.lowercased() == "upgrade: websocket" }),
              lines.contains(where: { $0.lowercased().hasPrefix("sec-websocket-accept:") &&
                  $0.dropFirst("sec-websocket-accept:".count).trimmingCharacters(in: .whitespaces) == expected })
        else { throw IPCError.invalidMessage }
    }

    deinit { Darwin.close(socket) }

    public func send(_ data: Data) throws {
        guard data.count <= IPCPaths.maximumMessageBytes else { throw IPCError.messageTooLarge }
        try sendFrame(data, opcode: 1)
    }

    private func sendFrame(_ data: Data, opcode: UInt8) throws {
        var frame = Data([0x80 | opcode])
        if data.count < 126 { frame.append(0x80 | UInt8(data.count)) }
        else if data.count <= 65535 {
            frame.append(0xfe)
            withUnsafeBytes(of: UInt16(data.count).bigEndian) { frame.append(contentsOf: $0) }
        } else {
            frame.append(0xff)
            withUnsafeBytes(of: UInt64(data.count).bigEndian) { frame.append(contentsOf: $0) }
        }
        let mask = (0..<4).map { _ in UInt8.random(in: 0...255) }
        frame.append(contentsOf: mask)
        for (index, byte) in data.enumerated() { frame.append(byte ^ mask[index % 4]) }
        try SocketIO.write(socket, frame: frame, deadline: deadline)
    }

    public func receive() throws -> Data {
        var message = Data()
        var continuing = false
        while true {
            let header = try take(2)
            let first = header[0], length = header[1], opcode = first & 15
            guard first & 0x70 == 0, length < 128 else { throw IPCError.invalidMessage }
            let final = first & 0x80 != 0
            let size = length < 126 ? UInt64(length) :
                try take(length == 126 ? 2 : 8).reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
            guard size <= UInt64(maximumBytes - message.count) else { throw IPCError.messageTooLarge }
            if opcode == 8 { throw IPCError.disconnected }
            if opcode == 9 || opcode == 10 {
                guard final, length < 126 else { throw IPCError.invalidMessage }
                let body = try take(Int(size))
                if opcode == 9 { try sendFrame(body, opcode: 10) }
                continue
            }
            guard opcode == (continuing ? 0 : 1) else { throw IPCError.invalidMessage }
            message.append(try take(Int(size)))
            if final { return message }
            continuing = true
        }
    }

    private func take(_ count: Int) throws -> Data {
        while buffer.count < count { try fill() }
        defer { buffer.removeFirst(count) }
        return Data(buffer.prefix(count))
    }

    private func fill() throws {
        try SocketIO.wait(socket, events: Int16(POLLIN), deadline: deadline)
        var bytes = [UInt8](repeating: 0, count: 32 * 1024)
        let count = Darwin.recv(socket, &bytes, bytes.count, 0)
        if count < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard count > 0 else { throw IPCError.disconnected }
        buffer.append(contentsOf: bytes.prefix(count))
    }
}
