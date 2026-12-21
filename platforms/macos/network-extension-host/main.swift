import Darwin
import Foundation
import NetworkExtension
import SystemExtensions

private final class TunnelController: NSObject, OSSystemExtensionRequestDelegate {
    let providerID: String
    let socket: String
    let uid: Int
    private var session: NETunnelProviderSession?
    private var observer: NSObjectProtocol?
    private var stopping = false

    init(providerID: String, socket: String, uid: Int) {
        self.providerID = providerID
        self.socket = socket
        self.uid = uid
    }

    func run() {
        // The backend owns this process. EOF on its private pipe requests stop.
        let input = FileHandle.standardInput
        input.readabilityHandler = { [weak self] handle in
            if handle.availableData.isEmpty {
                handle.readabilityHandler = nil
                DispatchQueue.main.async { self?.stop() }
            }
        }
        let request = OSSystemExtensionRequest.activationRequest(forExtensionWithIdentifier: providerID, queue: .main)
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        // Leave the request alive so approval in System Settings can resume this connection.
        DispatchQueue.main.asyncAfter(deadline: .now() + 150) { [weak self] in
            if self?.session == nil { exit(2) }
        }
    }

    func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        exit(1)
    }

    func request(_ request: OSSystemExtensionRequest,
                 actionForReplacingExtension existing: OSSystemExtensionProperties,
                 withExtension replacement: OSSystemExtensionProperties) -> OSSystemExtensionRequest.ReplacementAction {
        .replace
    }

    func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        switch result {
        case .completed: load()
        case .willCompleteAfterReboot: exit(3)
        @unknown default: exit(1)
        }
    }

    private func load() {
        NETunnelProviderManager.loadAllFromPreferences { managers, error in
            DispatchQueue.main.async {
                guard error == nil else { exit(1) }
                if let manager = managers?.first(where: {
                    ($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier == self.providerID
                }) {
                    if manager.isEnabled {
                        self.start(manager)
                    } else {
                        self.save(manager)
                    }
                } else {
                    let manager = NETunnelProviderManager()
                    let proto = NETunnelProviderProtocol()
                    proto.providerBundleIdentifier = self.providerID
                    proto.serverAddress = "TunGo"
                    proto.disconnectOnSleep = false
                    manager.protocolConfiguration = proto
                    manager.localizedDescription = "TunGo"
                    self.save(manager)
                }
            }
        }
    }

    private func save(_ manager: NETunnelProviderManager) {
        manager.isEnabled = true
        manager.saveToPreferences { error in
            guard error == nil else { exit(1) }
            manager.loadFromPreferences { error in
                DispatchQueue.main.async {
                    guard error == nil else { exit(1) }
                    self.start(manager)
                }
            }
        }
    }

    private func start(_ manager: NETunnelProviderManager) {
        guard let connection = manager.connection as? NETunnelProviderSession else { exit(1) }
        guard connection.status == .disconnected || connection.status == .invalid else { exit(6) }
        session = connection
        observer = NotificationCenter.default.addObserver(forName: .NEVPNStatusDidChange,
                                                           object: connection, queue: .main) { [weak self] _ in
            self?.statusChanged()
        }
        do {
            try connection.startTunnel(options: ["socket": socket as NSString, "uid": NSNumber(value: uid)])
        } catch {
            exit(1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { self.statusChanged() }
    }

    private func statusChanged() {
        guard let session, session.status == .disconnected || session.status == .invalid else { return }
        if stopping { exit(0) }
        // Core completion and the final event travel over a separate socket.
        // Give the backend time to consume it before reporting a system-side failure.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if !self.stopping, session.status == .disconnected || session.status == .invalid { exit(1) }
        }
    }

    private func stop() {
        guard !stopping else { return }
        stopping = true
        guard let session else { exit(0) }
        session.stopVPNTunnel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { self.statusChanged() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { exit(5) }
    }
}

let arguments = CommandLine.arguments
if arguments.dropFirst().first == "--network-extension-control" {
    guard arguments.count == 4, let uid = Int(arguments[3]), uid == Int(getuid()),
          let providerID = Bundle.main.object(forInfoDictionaryKey: "TunGoPacketTunnelIdentifier") as? String else {
        exit(1)
    }
    // System Extensions require the containing app to be installed in Applications.
    guard Bundle.main.bundleURL.resolvingSymlinksInPath().deletingLastPathComponent().path == "/Applications" else {
        exit(4)
    }
    let controller = TunnelController(providerID: providerID, socket: arguments[2], uid: uid)
    controller.run()
    withExtendedLifetime(controller) { dispatchMain() }
}

// Keep Godot's binary name and resource lookup intact. The launcher is the
// bundle's main executable so macOS attributes extension requests to TunGo.
guard let engine = Bundle.main.object(forInfoDictionaryKey: "TunGoGameExecutable") as? String,
      let executable = Bundle.main.url(forAuxiliaryExecutable: engine) else { exit(1) }
var forwarded = ([executable.path] + arguments.dropFirst()).map { strdup($0) }
forwarded.append(nil)
execv(executable.path, &forwarded)
exit(1)
