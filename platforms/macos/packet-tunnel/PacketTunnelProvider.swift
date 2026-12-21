import Darwin
import Foundation
import NetworkExtension

private let tunnelError = NSError(domain: "TunGo.PacketTunnel", code: 1)

private struct TunnelSettings: Decodable {
    struct Route: Decodable {
        let address: String
        let mask: String
        let prefix: Int
    }

    let remote: String
    let mtu: Int
    let ipv4: Route?
    let ipv6: Route?
    let routes4: [Route]
    let routes6: [Route]
    let dns: [String]

    var networkSettings: NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: remote)
        settings.mtu = NSNumber(value: mtu)
        if let ipv4 {
            let ip = NEIPv4Settings(addresses: [ipv4.address], subnetMasks: [ipv4.mask])
            ip.includedRoutes = routes4.map { NEIPv4Route(destinationAddress: $0.address, subnetMask: $0.mask) }
            if !remote.contains(":") {
                ip.excludedRoutes = [NEIPv4Route(destinationAddress: remote, subnetMask: "255.255.255.255")]
            }
            settings.ipv4Settings = ip
        }
        if let ipv6 {
            let ip = NEIPv6Settings(addresses: [ipv6.address], networkPrefixLengths: [NSNumber(value: ipv6.prefix)])
            ip.includedRoutes = routes6.map {
                NEIPv6Route(destinationAddress: $0.address, networkPrefixLength: NSNumber(value: $0.prefix))
            }
            if remote.contains(":") {
                ip.excludedRoutes = [NEIPv6Route(destinationAddress: remote, networkPrefixLength: 128)]
            }
            settings.ipv6Settings = ip
        }
        if !dns.isEmpty {
            let resolver = NEDNSSettings(servers: dns)
            resolver.matchDomains = [""]
            settings.dnsSettings = resolver
        }
        return settings
    }
}

final class PacketTunnelProvider: NEPacketTunnelProvider {
    private let queue = DispatchQueue(label: "io.github.jscommander.tungo.packet-tunnel")
    private var startCompletion: ((Error?) -> Void)?
    private var stopCompletions: [() -> Void] = []
    private var session: UInt = 0
    private var reader: DispatchSourceRead?
    private var flowSocket: Int32 = -1
    private var flowReadPending = false

    override func startTunnel(options: [String: NSObject]?, completionHandler: @escaping (Error?) -> Void) {
        // A start from System Settings has no live backend or profile attached.
        guard let socket = options?["socket"] as? String, socket.hasPrefix("/"),
              let uid = (options?["uid"] as? NSNumber)?.int32Value, uid > 0 else {
            completionHandler(tunnelError)
            return
        }
        queue.async {
            guard self.session == 0 else { completionHandler(tunnelError); return }
            self.startCompletion = completionHandler
            let owner = Unmanaged.passRetained(self).toOpaque()
            self.session = socket.withCString {
                TunGoStart(UnsafeMutablePointer(mutating: $0), uid, owner, openPackets, clearPackets, finishTunnel)
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        queue.async {
            guard self.session != 0 else { completionHandler(); return }
            self.stopCompletions.append(completionHandler)
            TunGoStop(self.session)
        }
    }

    fileprivate func open(_ data: Data) -> Int32 {
        guard let settings = try? JSONDecoder().decode(TunnelSettings.self, from: data) else { return -1 }
        var sockets: [Int32] = [-1, -1]
        guard socketpair(AF_UNIX, SOCK_DGRAM, 0, &sockets) == 0 else { return -1 }
        for fd in sockets {
            var size: Int32 = 256 * 1024
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0, fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &size, socklen_t(MemoryLayout<Int32>.size)) == 0,
                  setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &size, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                sockets.forEach { _ = Darwin.close($0) }
                return -1
            }
        }
        if apply(settings.networkSettings) {
            let opened = queue.sync {
                guard stopCompletions.isEmpty, reader == nil else { return false }
                startPacketPump(sockets[0])
                reasserting = false
                completeStart(nil)
                return true
            }
            if opened { return sockets[1] }
        }
        _ = apply(nil)
        sockets.forEach { _ = Darwin.close($0) }
        return -1
    }

    fileprivate func closePackets() -> Int32 {
        queue.sync {
            stopPacketPump()
            if stopCompletions.isEmpty { reasserting = true }
        }
        return apply(nil) ? 0 : -1
    }

    fileprivate func finish(failed: Bool) {
        queue.async {
            let wasStarting = self.startCompletion != nil
            let stopping = self.stopCompletions
            self.stopCompletions.removeAll()
            self.stopPacketPump()
            self.reasserting = false
            self.completeStart(tunnelError)
            TunGoRelease(self.session)
            self.session = 0
            if !stopping.isEmpty {
                stopping.forEach { $0() }
            } else if !wasStarting {
                self.cancelTunnelWithError(failed ? tunnelError : nil)
            }
        }
    }

    private func completeStart(_ error: Error?) {
        let callback = startCompletion
        startCompletion = nil
        callback?(error)
    }

    // Called on the Go worker, never on the provider's control queue.
    private func apply(_ settings: NEPacketTunnelNetworkSettings?) -> Bool {
        let signal = DispatchSemaphore(value: 0)
        var applied = false
        setTunnelNetworkSettings(settings) { error in
            applied = error == nil
            signal.signal()
        }
        return signal.wait(timeout: .now() + 8) == .success && applied
    }

    private func startPacketPump(_ fd: Int32) {
        flowSocket = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.writePackets(from: fd) }
        source.setCancelHandler { _ = Darwin.close(fd) }
        reader = source
        source.resume()
        readPackets()
    }

    private func stopPacketPump() {
        flowSocket = -1
        reader?.cancel()
        reader = nil
    }

    private func readPackets() {
        guard flowSocket >= 0, !flowReadPending else { return }
        flowReadPending = true
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            self.queue.async {
                self.flowReadPending = false
                guard self.flowSocket >= 0 else { return }
                // A full queue drops packets instead of blocking Network Extension callbacks.
                for packet in packets {
                    packet.withUnsafeBytes { bytes in
                        _ = Darwin.send(self.flowSocket, bytes.baseAddress, bytes.count, 0)
                    }
                }
                self.readPackets()
            }
        }
    }

    private func writePackets(from fd: Int32) {
        guard fd == flowSocket else { return }
        var buffer = [UInt8](repeating: 0, count: 65535)
        var packets: [Data] = []
        var families: [NSNumber] = []
        for _ in 0..<32 {
            let count = buffer.withUnsafeMutableBytes { Darwin.recv(fd, $0.baseAddress, $0.count, 0) }
            guard count > 0 else { break }
            let version = buffer[0] >> 4
            guard version == 4 || version == 6 else { continue }
            packets.append(Data(buffer.prefix(count)))
            families.append(NSNumber(value: version == 4 ? AF_INET : AF_INET6))
        }
        if !packets.isEmpty { packetFlow.writePackets(packets, withProtocols: families) }
    }
}

private func openPackets(_ owner: UnsafeMutableRawPointer?, _ data: UnsafeRawPointer?, _ size: Int) -> Int32 {
    guard let owner, let data else { return -1 }
    return Unmanaged<PacketTunnelProvider>.fromOpaque(owner).takeUnretainedValue().open(Data(bytes: data, count: size))
}

private func clearPackets(_ owner: UnsafeMutableRawPointer?) -> Int32 {
    guard let owner else { return -1 }
    return Unmanaged<PacketTunnelProvider>.fromOpaque(owner).takeUnretainedValue().closePackets()
}

private func finishTunnel(_ owner: UnsafeMutableRawPointer?, _ failed: Int32) {
    guard let owner else { return }
    Unmanaged<PacketTunnelProvider>.fromOpaque(owner).takeRetainedValue().finish(failed: failed != 0)
}
