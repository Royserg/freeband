#if os(iOS)
import Combine
import CoreBluetooth
import UIKit

/// This central owns only the iOS permission request. BandLink keeps its connection.
@MainActor final class SharingRequest: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    enum State { case idle, checking, authorized, checkSettings }
    @Published private(set) var state = State.idle
    private var central: CBCentralManager?
    private var target: UUID?
    private var device: CBPeripheral?
    private var canRequest: (() -> Bool)?

    func ask(_ identifier: UUID, canRequest: @escaping () -> Bool) {
        guard central == nil, canRequest() else { return }
        target = identifier
        self.canRequest = canRequest
        state = .checking
        let manager = CBCentralManager(delegate: self, queue: .main)
        central = manager
        DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self, weak manager] in
            guard let self, let manager, self.central === manager else { return }
            self.finish(self.device?.ancsAuthorized == true ? .authorized : .checkSettings)
        }
    }

    func finish(_ result: State = .idle) {
        central?.delegate = nil
        if let device { central?.cancelPeripheralConnection(device) }
        central = nil
        target = nil
        device = nil
        canRequest = nil
        state = result
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central === self.central, let target else { return }
        guard central.state == .poweredOn else {
            if central.state != .unknown && central.state != .resetting { finish(.checkSettings) }
            return
        }
        guard device == nil else { return }
        guard let peripheral = central.retrieveConnectedPeripherals(withServices: [BandLink.fe95])
            .first(where: { $0.identifier == target }) else { finish(.checkSettings); return }
        if peripheral.ancsAuthorized { finish(.authorized); return }
        guard UIApplication.shared.applicationState == .active, canRequest?() == true else {
            finish(.checkSettings)
            return
        }
        device = peripheral
        central.connect(peripheral, options: [CBConnectPeripheralOptionRequiresANCS: true])
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard self.central === central, target == peripheral.identifier else { return }
        if peripheral.ancsAuthorized { finish(.authorized) }
    }

    func centralManager(_ central: CBCentralManager, didUpdateANCSAuthorizationFor peripheral: CBPeripheral) {
        guard self.central === central, target == peripheral.identifier else { return }
        finish(peripheral.ancsAuthorized ? .authorized : .checkSettings)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        if self.central === central, target == peripheral.identifier { finish(.checkSettings) }
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        if self.central === central, target == peripheral.identifier { finish(.checkSettings) }
    }
}
#endif
