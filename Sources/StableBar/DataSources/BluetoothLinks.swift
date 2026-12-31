import CoreBluetooth
import Foundation
import IOBluetooth

/// Tells when Bluetooth devices connect and disconnect. `BluetoothLinks` drives it; tests replace it with a fake.
@MainActor
protocol BluetoothLinkListening: AnyObject {
    /// Whether the person already allowed Bluetooth access. Reading it never asks for it.
    var isAllowed: Bool { get }
    /// Calls `connected` with a device's normalized address each time one connects. Returns whether macOS accepted it.
    func listenForConnects(_ connected: @escaping @MainActor (String) -> Void) -> Bool
    /// Calls `disconnected` when the device at `address` disconnects, until `stopListening`. Returns whether macOS
    /// accepted it.
    func listenForDisconnect(of address: String, _ disconnected: @escaping @MainActor () -> Void) -> Bool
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
    func listen() {
        guard !listensForConnects, listener.isAllowed else { return }
        listensForConnects = listener.listenForConnects { [weak self] address in
            self?.follow([address])
            self?.refresh()
        }
    }

    /// Listens for the disconnect of each device in `addresses`, the connected ones. macOS reports connects for all
    /// devices at once, but disconnects only device by device.
    func follow(_ addresses: [String]) {
        guard listensForConnects else { return }
        for address in addresses where !address.isEmpty && !followed.contains(address) {
            let accepted = listener.listenForDisconnect(of: address) { [weak self] in
                guard let self, followed.remove(address) != nil else { return }
                listener.stopListening(to: address)
                refresh()
            }
            if accepted { followed.insert(address) }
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

/// `IOBluetooth`'s notifications, which it sends on the run loop they were registered on, the main one here.
@MainActor
private final class SystemBluetoothLinks: NSObject, BluetoothLinkListening {
    private var connected: (@MainActor (String) -> Void)?
    private var disconnects: [String: (registration: IOBluetoothUserNotification, disconnected: @MainActor () -> Void)] = [:]

    var isAllowed: Bool { CBManager.authorization == .allowedAlways }

    func listenForConnects(_ connected: @escaping @MainActor (String) -> Void) -> Bool {
        self.connected = connected
        return IOBluetoothDevice.register(forConnectNotifications: self, selector: #selector(deviceConnected(_:device:))) != nil
    }

    func listenForDisconnect(of address: String, _ disconnected: @escaping @MainActor () -> Void) -> Bool {
        guard let device = IOBluetoothDevice(addressString: address),
              let registration = device.register(forDisconnectNotification: self, selector: #selector(deviceDisconnected(_:device:))) else {
            return false
        }
        disconnects[address] = (registration, disconnected)
        return true
    }

    func stopListening(to address: String) {
        disconnects.removeValue(forKey: address)?.registration.unregister()
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        connected?(BluetoothDevice.normalize(address: address))
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        guard let address = device.addressString else { return }
        disconnects[BluetoothDevice.normalize(address: address)]?.disconnected()
    }
}
