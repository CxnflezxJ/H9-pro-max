import Foundation
import CoreBluetooth
import Combine

class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var isConnected = false
    @Published var isScanning = false
    @Published var connectedName = "-"
    @Published var statusMessage = "พร้อมเชื่อมต่อ Bluetooth"
    @Published var discoveredPeripherals: [CBPeripheral] = []

    private var centralManager: CBCentralManager!
    private var targetPeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?

    private let serviceUUID = CBUUID(string: "AE00")
    private let writeUUID = CBUUID(string: "AE01")
    private let notifyUUID = CBUUID(string: "AE02")
    private let savedWatchKey = "SavedWatchUUID"

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            statusMessage = "Bluetooth พร้อมใช้งาน กดสแกนเพื่อเชื่อมต่อ"
            tryAutoReconnect()
        } else {
            isConnected = false
            isScanning = false
            statusMessage = "กรุณาเปิด Bluetooth บน iPhone"
        }
    }

    private func tryAutoReconnect() {
        // 1. เช็กอุปกรณ์ที่เคยเชื่อมต่อไว้
        if let uuidStr = UserDefaults.standard.string(forKey: savedWatchKey),
           let uuid = UUID(uuidString: uuidStr) {
            let known = centralManager.retrievePeripherals(withIdentifiers: [uuid])
            if let first = known.first {
                connect(to: first)
                return
            }
        }
        // 2. เช็กอุปกรณ์ AE00 ที่ต่อกับระบบ iOS อยู่แล้ว
        let connected = centralManager.retrieveConnectedPeripherals(withServices: [serviceUUID])
        if let first = connected.first {
            connect(to: first)
        }
    }

    func startScan() {
        guard centralManager.state == .poweredOn else {
            statusMessage = "Bluetooth ยังไม่เปิด"
            return
        }
        discoveredPeripherals.removeAll()

        // ดึงตัวที่ต่อค้างในระบบ iOS มาแสดงด้วย
        let systemConnected = centralManager.retrieveConnectedPeripherals(withServices: [serviceUUID])
        for p in systemConnected where !discoveredPeripherals.contains(where: { $0.identifier == p.identifier }) {
            discoveredPeripherals.append(p)
        }

        isScanning = true
        statusMessage = "กำลังสแกนหานาฬิกา..."
        centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])

        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self = self, self.isScanning else { return }
            self.stopScan()
        }
    }

    func stopScan() {
        centralManager.stopScan()
        isScanning = false
        if !isConnected {
            statusMessage = discoveredPeripherals.isEmpty ? "ไม่พบอุปกรณ์ ลองตัดต่อ Bluetooth นาฬิกาใหม่" : "เลือกนาฬิกาจากรายการด้านล่าง"
        }
    }

    func connect(to peripheral: CBPeripheral) {
        stopScan()
        targetPeripheral = peripheral
        statusMessage = "กำลังเชื่อมต่อ \(peripheral.name ?? "Watch")..."
        centralManager.connect(peripheral, options: nil)
    }

    func disconnect() {
        if let p = targetPeripheral {
            centralManager.cancelPeripheralConnection(p)
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard let name = peripheral.name, !name.isEmpty else { return }
        if !discoveredPeripherals.contains(where: { $0.identifier == peripheral.identifier }) {
            discoveredPeripherals.append(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        isConnected = true
        connectedName = peripheral.name ?? "H9 Pro Max"
        statusMessage = "เชื่อมต่อ \(connectedName) สำเร็จ"
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: savedWatchKey)

        peripheral.delegate = self
        peripheral.discoverServices([serviceUUID])
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        writeCharacteristic = nil
        statusMessage = "นาฬิกาตัดการเชื่อมต่อ กำลังรอเชื่อมต่อใหม่..."
        centralManager.connect(peripheral, options: nil)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services where service.uuid == serviceUUID {
            peripheral.discoverCharacteristics([writeUUID, notifyUUID], for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        for char in chars {
            if char.uuid == writeUUID {
                writeCharacteristic = char
            } else if char.uuid == notifyUUID {
                peripheral.setNotifyValue(true, for: char)
            }
        }
        if writeCharacteristic != nil {
            runHandshake()
        }
    }

        func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let bytes = [UInt8](data)
        // ตอบกลับ ACK ตามโปรโตคอล OpenWatch (0xDC)
        if bytes.count >= 6 {
            let header = bytes[0]
            let cmdGroup = bytes[3]
            let needAck = bytes[4]
            let subCmd = bytes[5]
            if header == 0xCD && needAck != 0x00 {
                let ackPacket: [UInt8] = [0xDC, 0x00, 0x05, cmdGroup, 0x00, subCmd, 0x00, 0x01, 0x00]
                sendRawPacket(Data(ackPacket))
            }
        }
    }


    // MARK: - OpenWatch (LJ736 / LaxaFit) Protocol Commands

    private func makeFrame(cmdGroup: UInt8, subCmd: UInt8, payload: [UInt8] = []) -> Data {
        let totalInnerLen = 5 + payload.count
        var bytes: [UInt8] = [
            0xCD,
            UInt8((totalInnerLen >> 8) & 0xFF),
            UInt8(totalInnerLen & 0xFF),
            cmdGroup,
            0x01,
            subCmd,
            UInt8((payload.count >> 8) & 0xFF),
            UInt8(payload.count & 0xFF)
        ]
        bytes.append(contentsOf: payload)
        return Data(bytes)
    }

    private func runHandshake() {
        // 1. Bind
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            let bind = self.makeFrame(cmdGroup: 0x13, subCmd: 0x03, payload: [0x01, 0x00, 0x00, 0x00, 0x00, 0x01])
            self.sendRawPacket(bind)
        }
        // 2. Sync Time (ใช้ปฏิทิน ค.ศ. เสมอ)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self else { return }
            self.syncTime()
        }
        // 3. เปิดสวิตช์รับแจ้งเตือนบนนาฬิกา (16 flags)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) { [weak self] in
            guard let self = self else { return }
            let enablePush = self.makeFrame(cmdGroup: 0x12, subCmd: 0x07, payload: Array(repeating: 0x01, count: 16))
            self.sendRawPacket(enablePush)
            self.statusMessage = "พร้อมส่งข้อมูลเข้านาฬิกาแล้ว!"
        }
    }

    func syncTime() {
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        let y = UInt32(max(0, min(63, cal.component(.year, from: now) - 2000)))
        let m = UInt32(cal.component(.month, from: now))
        let d = UInt32(cal.component(.day, from: now))
        let hr = UInt32(cal.component(.hour, from: now))
        let min = UInt32(cal.component(.minute, from: now))
        let sec = UInt32(cal.component(.second, from: now))

        let packed: UInt32 = (y << 26) | (m << 22) | (d << 17) | (hr << 12) | (min << 6) | sec
        let payload: [UInt8] = [
            UInt8((packed >> 24) & 0xFF),
            UInt8((packed >> 16) & 0xFF),
            UInt8((packed >> 8) & 0xFF),
            UInt8(packed & 0xFF)
        ]
        sendRawPacket(makeFrame(cmdGroup: 0x12, subCmd: 0x01, payload: payload))
    }

    func findWatch() {
        sendRawPacket(makeFrame(cmdGroup: 0x12, subCmd: 0x0B, payload: [0x01]))
        statusMessage = "ส่งคำสั่งสั่นค้นหานาฬิกาแล้ว"
    }

    func sendStepNotification(steps: Int, distanceKm: Double) {
        let text = String(format: "Steps: %d ก้าว (%.2f กม.)", steps, distanceKm)
        sendNotification(typeId: 0x03, text: text)
    }

    func sendNotification(typeId: UInt8 = 0x03, text: String) {
        let cleanText = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanText.isEmpty else { return }

        let textBytes = utf8Truncated(cleanText, maxBytes: 95)
        var payload: [UInt8] = [typeId]
        payload.append(contentsOf: textBytes)

        let packet = makeFrame(cmdGroup: 0x12, subCmd: 0x12, payload: payload)
        sendRawPacket(packet)
        statusMessage = "ส่งไปนาฬิกาแล้ว: \(cleanText)"
    }

    private func utf8Truncated(_ text: String, maxBytes: Int) -> [UInt8] {
        var result: [UInt8] = []
        for scalar in text.unicodeScalars {
            let scalarBytes = Array(String(scalar).utf8)
            if result.count + scalarBytes.count > maxBytes { break }
            result.append(contentsOf: scalarBytes)
        }
        return result
    }

    private func sendRawPacket(_ data: Data) {
        guard let peripheral = targetPeripheral, let char = writeCharacteristic else {
            statusMessage = "ยังไม่ได้เชื่อมต่อนาฬิกา (ไม่พบช่อง AE01)"
            return
        }
        let chunkSize = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
        let bytes = Array(data)
        var offset = 0
        var chunkIndex = 0

        while offset < bytes.count {
            let end = min(offset + chunkSize, bytes.count)
            let chunk = Data(bytes[offset..<end])
            let delay = Double(chunkIndex) * 0.03
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                peripheral.writeValue(chunk, for: char, type: .withoutResponse)
            }
            offset = end
            chunkIndex += 1
        }
    }
}
