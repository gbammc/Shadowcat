#if os(macOS)
import Darwin
import Foundation
import Libbox

@objc(ShadowcatSystemTunnelCommand)
private protocol SystemTunnelCommand {
    func connectToCommandServer(reply: @escaping (FileHandle?, NSError?) -> Void)
}

private enum CommandConnection {
    static func interface() -> NSXPCInterface {
        let interface = NSXPCInterface(with: SystemTunnelCommand.self)
        interface.setClasses(
            NSSet(object: FileHandle.self) as! Set<AnyHashable>,
            for: #selector(SystemTunnelCommand.connectToCommandServer(reply:)),
            argumentIndex: 0,
            ofReply: true
        )
        return interface
    }

    static func signingRequirement(for identifier: String) -> String {
        "identifier \"\(identifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"4Y65NZLKET\""
    }

    static var systemError: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

#if SHADOWCAT_SYSTEM_EXTENSION
final class SystemTunnelCommandService: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    static let shared = SystemTunnelCommandService()
    private let lock = NSLock()
    private var reservation: UUID?
    private var endpoint: (userID: uid_t, socketPath: String)?

    func reserve() throws -> UUID {
        try lock.withLock {
            guard reservation == nil else { throw POSIXError(.EBUSY) }
            let lease = UUID()
            reservation = lease
            return lease
        }
    }

    func publish(userID: uid_t, socketPath: String) {
        lock.withLock { endpoint = (userID, socketPath) }
    }

    func unpublish() {
        lock.withLock { endpoint = nil }
    }

    func release(_ lease: UUID) {
        lock.withLock {
            guard reservation == lease else { return }
            endpoint = nil
            reservation = nil
        }
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.setCodeSigningRequirement(CommandConnection.signingRequirement(for: "me.alvinzhu.Shadowcat"))
        connection.exportedInterface = CommandConnection.interface()
        connection.exportedObject = Handler(userID: connection.effectiveUserIdentifier, service: self)
        connection.resume()
        return true
    }

    private func connect(userID: uid_t) throws -> FileHandle {
        try lock.withLock {
            guard let endpoint, endpoint.userID == userID else { throw POSIXError(.ENOTCONN) }
            return try connect(to: endpoint.socketPath)
        }
    }

    private func connect(to path: String) throws -> FileHandle {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = path.utf8CString
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
            throw POSIXError(.ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            bytes.withUnsafeBytes { destination.copyBytes(from: $0) }
        }

        let descriptor = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw CommandConnection.systemError }
        guard Darwin.fcntl(descriptor, F_SETFL, O_NONBLOCK) == 0 else {
            let error = CommandConnection.systemError
            Darwin.close(descriptor)
            throw error
        }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard status == 0 else {
            let error = CommandConnection.systemError
            Darwin.close(descriptor)
            throw error
        }
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    private final class Handler: NSObject, SystemTunnelCommand {
        let userID: uid_t
        let service: SystemTunnelCommandService

        init(userID: uid_t, service: SystemTunnelCommandService) {
            self.userID = userID
            self.service = service
        }

        func connectToCommandServer(reply: @escaping (FileHandle?, NSError?) -> Void) {
            do {
                reply(try service.connect(userID: userID), nil)
            } catch {
                reply(nil, error as NSError)
            }
        }
    }
}
#else
final class SystemTunnelCommandDialer: NSObject, LibboxXPCDialerProtocol {
    func dialXPC(_ descriptor: UnsafeMutablePointer<Int32>?) throws {
        guard let descriptor else { throw POSIXError(.EINVAL) }
        let connection = NSXPCConnection(machServiceName: TunnelConfiguration.systemExtensionMachService)
        connection.setCodeSigningRequirement(
            CommandConnection.signingRequirement(for: TunnelConfiguration.systemExtensionIdentifier)
        )
        connection.remoteObjectInterface = CommandConnection.interface()
        connection.resume()
        defer { connection.invalidate() }

        let response = CommandResponse()
        let proxy = connection.remoteObjectProxyWithErrorHandler { response.finish(.failure($0)) }
        guard let server = proxy as? SystemTunnelCommand else { throw POSIXError(.ENOTCONN) }
        server.connectToCommandServer { handle, error in
            if let error {
                response.finish(.failure(error))
            } else if let handle {
                let copy = Darwin.dup(handle.fileDescriptor)
                response.finish(copy >= 0 ? .success(copy) : .failure(CommandConnection.systemError))
            } else {
                response.finish(.failure(POSIXError(.ENOTCONN)))
            }
        }
        descriptor.pointee = try response.wait()
    }

    private final class CommandResponse: @unchecked Sendable {
        private let lock = NSLock()
        private let ready = DispatchSemaphore(value: 0)
        private var awaitingReply = true
        private var result: Result<Int32, Error>?

        func finish(_ result: Result<Int32, Error>) {
            lock.withLock {
                guard awaitingReply, self.result == nil else {
                    if case .success(let descriptor) = result { Darwin.close(descriptor) }
                    return
                }
                self.result = result
                ready.signal()
            }
        }

        func wait() throws -> Int32 {
            _ = ready.wait(timeout: .now() + .seconds(2))
            let value = lock.withLock {
                awaitingReply = false
                return result
            }
            guard let value else { throw POSIXError(.ETIMEDOUT) }
            return try value.get()
        }
    }
}
#endif
#endif
