import Foundation
import Network

enum ResolverError: Error {
    case lookupFailed(String, Int32)
    case timedOut
}

/// Looks a host up once and dials only the addresses it checked, so the answer can't change
/// between the check and the connection.
enum Resolver {
    /// The lookup blocks, so it runs off the shared async threads.
    static func allowedAddresses(host: String) async throws -> [NWEndpoint.Host] {
        let found = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[[UInt8]], any Error>) in
            DispatchQueue.global().async {
                do {
                    continuation.resume(returning: try addresses(of: host))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
        return found.filter { !AddressRules.isForbidden($0) }.compactMap(endpointHost)
    }

    /// Tries each address in turn, so an unreachable IPv6 address falls back to IPv4.
    static func connect(to addresses: [NWEndpoint.Host], port: Int) async throws -> NetworkConnection<TCP> {
        var lastError: any Error = ResolverError.timedOut
        for address in addresses {
            let connection = NetworkConnection(to: .hostPort(host: address, port: NWEndpoint.Port(integerLiteral: UInt16(port)))) { TCP() }
            do {
                try await waitUntilEstablished(connection)
                return connection
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    static let connectTimeout = Duration.seconds(10)

    /// Asking for the establishment report opens the connection. A refused address goes to `waiting`
    /// and retries, so that counts as a failure here.
    static func waitUntilEstablished(_ connection: NetworkConnection<TCP>) async throws {
        let (states, continuation) = AsyncStream.makeStream(of: NetworkChannel<TCP>.State.self)
        connection.onStateUpdate { _, state in continuation.yield(state) }
        let established = try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask { try await connection.establishmentReport().duration >= 0 }
            group.addTask { try await waitUntilReady(states) }
            group.addTask {
                try await Task.sleep(for: connectTimeout)
                return false
            }
            let first = try await group.next()
            group.cancelAll()
            return first == true
        }
        guard established else {
            throw ResolverError.timedOut
        }
    }

    static func waitUntilReady(_ states: AsyncStream<NetworkChannel<TCP>.State>) async throws -> Bool {
        for await state in states {
            switch state {
            case .ready:
                return true
            case .failed(let error), .waiting(let error):
                throw error
            default:
                continue
            }
        }
        return false
    }

    static func endpointHost(_ bytes: [UInt8]) -> NWEndpoint.Host? {
        switch bytes.count {
        case 4: IPv4Address(Data(bytes)).map { .ipv4($0) }
        case 16: IPv6Address(Data(bytes)).map { .ipv6($0) }
        default: nil
        }
    }

    static func addresses(of host: String) throws -> [[UInt8]] {
        var hints = unsafe addrinfo()
        unsafe hints.ai_socktype = SOCK_STREAM
        var list: UnsafeMutablePointer<addrinfo>?
        let status = unsafe getaddrinfo(host, nil, &hints, &list)
        guard status == 0 else {
            throw ResolverError.lookupFailed(host, status)
        }
        defer { unsafe freeaddrinfo(list) }
        var found: [[UInt8]] = []
        var cursor = unsafe list
        while let entry = unsafe cursor {
            let info = unsafe entry.pointee
            if let socketAddress = unsafe info.ai_addr {
                if unsafe info.ai_family == AF_INET {
                    let address = unsafe UnsafeRawPointer(socketAddress).load(as: sockaddr_in.self)
                    found.append(withUnsafeBytes(of: address.sin_addr) { unsafe Array($0) })
                } else if unsafe info.ai_family == AF_INET6 {
                    let address = unsafe UnsafeRawPointer(socketAddress).load(as: sockaddr_in6.self)
                    found.append(withUnsafeBytes(of: address.sin6_addr) { unsafe Array($0) })
                }
            }
            unsafe cursor = unsafe info.ai_next
        }
        return found
    }
}

/// Addresses the proxy never dials: this Mac, the local network, link-local and multicast,
/// and the IPv6 forms that carry such an IPv4 address.
enum AddressRules {
    static func isForbidden(_ bytes: [UInt8]) -> Bool {
        switch bytes.count {
        case 4: isForbiddenIPv4(bytes)
        case 16: isForbiddenIPv6(bytes)
        default: true
        }
    }

    static func isForbiddenIPv4(_ address: [UInt8]) -> Bool {
        let first = address[0]
        let second = address[1]
        return first == 0 // this network
            || first == 10 // private
            || first == 127 // loopback
            || (first == 100 && (64...127).contains(second)) // shared address space
            || (first == 169 && second == 254) // link-local, cloud metadata
            || (first == 172 && (16...31).contains(second)) // private
            || (first == 192 && second == 168) // private
            || first >= 224 // multicast, reserved, broadcast
    }

    static func isForbiddenIPv6(_ address: [UInt8]) -> Bool {
        if address[0..<12].allSatisfy({ $0 == 0 }) {
            return true // unspecified, loopback, IPv4-compatible
        }
        let isIPv4Mapped = address[0..<10].allSatisfy { $0 == 0 } && address[10] == 0xFF && address[11] == 0xFF
        let isNAT64 = address[0..<4] == [0x00, 0x64, 0xFF, 0x9B]
        if isIPv4Mapped || isNAT64 {
            return isForbiddenIPv4(Array(address[12...]))
        }
        if address[0] == 0x20, address[1] == 0x02 {
            return isForbiddenIPv4(Array(address[2..<6])) // 6to4
        }
        return address[0] == 0xFF // multicast
            || (address[0] & 0xFE) == 0xFC // unique local
            || (address[0] == 0xFE && (address[1] & 0xC0) == 0x80) // link-local
    }
}
