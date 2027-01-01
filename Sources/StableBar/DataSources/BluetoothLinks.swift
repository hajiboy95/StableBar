import CoreBluetooth
import Foundation
import IOBluetooth

/// Tells when Bluetooth devices connect and disconnect. `BluetoothLinks` drives it; tests replace it with a fake.
@MainActor
protocol BluetoothLinkListening: AnyObject {
    /// Whether the person already allowed Bluetooth access. Reading it never asks for it.
    var isAllowed: Bool { get }
    /// Calls `connected` with a device's normalized address each time one connects. Returns whether macOS accepted it.
    func listenForConnects(_ connected: @escaping @MainActor (String) -> Void) async -> Bool
    /// Calls `disconnected` when the device at `address` disconnects, until `stopListening`. Returns whether macOS
    /// accepted it.
    func listenForDisconnect(of address: String, _ disconnected: @escaping @MainActor () -> Void) async -> Bool
    func stopListening(to address: String)
}

/// Refreshes the bluetooth providers when a device connects or disconnects, once Bluetooth access is allowed. It never
/// asks for access: without it, the providers only poll. One instance serves every provider and posts
/// `changedNotification` after each change.
@MainActor
final class BluetoothLinks {
    static let shared = BluetoothLinks(listener: SystemBluetoothLinks())
    nonisolated static let changedNotification = Notification.Name("BluetoothLinksChanged")

    private let listener: any BluetoothLinkListening
    private let delays: [Duration]
    private let changed: @MainActor () -> Void
    private var listensForConnects = false
    private var followed: Set<String> = []
    private var refreshes: Task<Void, Never>?

    /// Each change calls `changed` after every one of `delays`, counted from the change. macOS reports a change twice in
    /// a row, which the first delay merges, and learns a device's charge a moment after it connects, which the last one
    /// waits for.
    init(listener: any BluetoothLinkListening, delays: [Duration] = [.milliseconds(300), .seconds(3)],
         changed: @escaping @MainActor () -> Void = { NotificationCenter.default.post(name: changedNotification, object: nil) }) {
        self.listener = listener
        self.delays = delays
        self.changed = changed
    }

    /// Starts listening if access is allowed by now. Providers call it at each read, so access granted later counts
    /// from the next one on.
    func listen() async {
        guard !listensForConnects, listener.isAllowed else { return }
        // Set before the wait, so that a second provider reading meanwhile doesn't register too.
        listensForConnects = true
        listensForConnects = await listener.listenForConnects { [weak self] address in
            self?.refresh()
            Task { await self?.follow([address]) }
        }
    }

    /// Listens for the disconnect of each device in `addresses`, the connected ones. macOS reports connects for all
    /// devices at once, but disconnects only device by device.
    func follow(_ addresses: [String]) async {
        guard listensForConnects else { return }
        for address in addresses where !address.isEmpty && !followed.contains(address) {
            followed.insert(address)
            let accepted = await listener.listenForDisconnect(of: address) { [weak self] in
                guard let self, followed.remove(address) != nil else { return }
                listener.stopListening(to: address)
                refresh()
            }
            if !accepted { followed.remove(address) }
        }
    }

    private func refresh() {
        refreshes?.cancel()
        refreshes = Task { [delays, changed] in
            let start = ContinuousClock.now
            for delay in delays {
                try? await Task.sleep(until: start + delay)
                if Task.isCancelled { return }
                changed()
            }
        }
    }
}

/// `IOBluetooth`'s notifications. Registering waits on `bluetoothd`, so it happens off the main thread. macOS calls back
/// on the main thread or, for a Bluetooth Low Energy device, on a queue of its own.
@MainActor
private final class SystemBluetoothLinks: NSObject, BluetoothLinkListening {
    private final class Link {
        let disconnected: @MainActor () -> Void
        var registration: Registration?

        init(disconnected: @escaping @MainActor () -> Void) { self.disconnected = disconnected }
    }

    /// Carries a registration from the thread that made it to the main one, the only one to use it from then on.
    private struct Registration: @unchecked Sendable {
        let notification: IOBluetoothUserNotification
    }

    private var connected: (@MainActor (String) -> Void)?
    private var links: [String: Link] = [:]

    var isAllowed: Bool { CBManager.authorization == .allowedAlways }

    func listenForConnects(_ connected: @escaping @MainActor (String) -> Void) async -> Bool {
        self.connected = connected
        let accepted = try? await BlockingWork.run {
            IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(self.deviceConnected(_:device:))) != nil
        }
        return accepted ?? false
    }

    func listenForDisconnect(of address: String, _ disconnected: @escaping @MainActor () -> Void) async -> Bool {
        let link = Link(disconnected: disconnected)
        links[address] = link
        let registration = try? await BlockingWork.run {
            IOBluetoothDevice(addressString: address)?
                .register(forDisconnectNotification: self, selector: #selector(self.deviceDisconnected(_:device:)))
                .map(Registration.init(notification:))
        }
        // The device can disconnect, and even come back, before its registration arrives here.
        let isCurrent = links[address] === link
        guard let registration else {
            if isCurrent { links[address] = nil }
            return false
        }
        if isCurrent { link.registration = registration } else { registration.notification.unregister() }
        return true
    }

    func stopListening(to address: String) {
        links.removeValue(forKey: address)?.registration?.notification.unregister()
    }

    @objc private nonisolated func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        Task { @MainActor in connected?(BluetoothDevice.normalize(address: address)) }
    }

    @objc private nonisolated func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        Task { @MainActor in links[BluetoothDevice.normalize(address: address)]?.disconnected() }
    }
}
