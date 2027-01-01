import Foundation
import Testing
@testable import StableBar

@MainActor
private final class FakeLinks: BluetoothLinkListening {
    var isAllowed = true
    var connectRegistrations = 0
    var connected: ((String) -> Void)?
    var disconnects: [String: () -> Void] = [:]
    var stopped: [String] = []
    /// Runs while a registration waits on macOS.
    var whileRegistering: @MainActor () async -> Void = {}

    func listenForConnects(_ connected: @escaping @MainActor (String) -> Void) async -> Bool {
        connectRegistrations += 1
        self.connected = connected
        await whileRegistering()
        return true
    }

    func listenForDisconnect(of address: String, _ disconnected: @escaping @MainActor () -> Void) async -> Bool {
        disconnects[address] = disconnected
        await whileRegistering()
        return true
    }

    func stopListening(to address: String) {
        stopped.append(address)
    }
}

@Test @MainActor func bluetoothChangesAreFollowedOnlyOnceAccessIsAllowed() async {
    let fake = FakeLinks()
    fake.isAllowed = false
    let links = BluetoothLinks(listener: fake, delays: []) {}
    await links.listen()
    await links.follow(["AA"])
    #expect(fake.connectRegistrations == 0 && fake.disconnects.isEmpty)

    fake.isAllowed = true
    await links.listen()
    await links.listen()
    await links.follow(["AA", ""])
    #expect(fake.connectRegistrations == 1)
    #expect(Array(fake.disconnects.keys) == ["AA"])
}

@Test @MainActor func aBluetoothChangeReportedTwiceRefreshesOnce() async throws {
    let fake = FakeLinks()
    var refreshes = 0
    let links = BluetoothLinks(listener: fake, delays: [.milliseconds(50)]) { refreshes += 1 }
    await links.listen()

    fake.connected?("AA")
    fake.connected?("AA")
    try await awaitCondition { refreshes > 0 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(refreshes == 1)

    let disconnected = try #require(fake.disconnects["AA"])
    disconnected()
    disconnected()
    #expect(fake.stopped == ["AA"])
    try await awaitCondition { refreshes > 1 }
    try await Task.sleep(for: .milliseconds(150))
    #expect(refreshes == 2)

    // A device that comes back is followed again.
    fake.disconnects = [:]
    fake.connected?("AA")
    try await awaitCondition { fake.disconnects["AA"] != nil }
}

/// Registering waits on macOS, so another provider can read, or the device can go, before it is done.
@Test @MainActor func aBluetoothChangeWhileRegisteringIsNotLost() async throws {
    let fake = FakeLinks()
    var refreshes = 0
    let links = BluetoothLinks(listener: fake, delays: [.milliseconds(10)]) { refreshes += 1 }
    fake.whileRegistering = {
        fake.whileRegistering = {}
        await links.listen()
    }
    await links.listen()
    #expect(fake.connectRegistrations == 1)

    fake.whileRegistering = {
        fake.whileRegistering = {}
        fake.disconnects["AA"]?()
    }
    await links.follow(["AA"])
    #expect(fake.stopped == ["AA"])
    try await awaitCondition { refreshes == 1 }

    fake.disconnects = [:]
    await links.follow(["AA"])
    #expect(fake.disconnects["AA"] != nil)
}

@Test @MainActor func aBluetoothChangeIsReadAgainForTheChargeMacOSLearnsLater() async throws {
    let fake = FakeLinks()
    var refreshes = 0
    let links = BluetoothLinks(listener: fake, delays: [.milliseconds(10), .milliseconds(30)]) { refreshes += 1 }
    await links.listen()
    fake.connected?("AA")
    try await awaitCondition { refreshes == 2 }
}

@Test @MainActor func theBluetoothProviderRefreshesWhenADeviceConnectsOrDisconnects() {
    #expect(DataSourceType.bluetooth.changeNotifications == [BluetoothLinks.changedNotification])
}
