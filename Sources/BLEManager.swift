import Foundation
import CoreBluetooth
import Combine

enum WatchProtocolMode {
    case cdFitPro
    case dfLaxasfit
}

class BLEManager: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var isConnected = false
    @Published var isScanning = false
    @Published var connectedName = "-"
    @Published var statusMessage = "พร้อมเชื่อมต่อ Bluetooth"
    @Published var debugLog = "กดเชื่อมต่อเพื่อดูรหัสช่องสัญญาณของนาฬิกา"
    @Published var discoveredPeripherals: [CBPeripheral] = []

    private var centralManager: CBCentralManager!
    private var targetPeripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var allWritableChars: [CBCharacteristic] = []
    private var foundItems: [String] = []
    private var hasRunHandshake = false
    private var protocolMode: WatchProtocolMode = .cdFitPro
    private let savedWatchKey = "SavedWatchUUID"

    private let knownLookupServices: [CBUUID] = [
        CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9D"),
        CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9F"),
        CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E"),
        CBUUID(string: "FF00"),
        CBUUID(string: "FFF0"),
        CBUUID(string: "FFE0"),
        CBUUID(string: "AE00"),
        CBUUID(string: "180F"),
        CBUUID(string: "180A")
    ]

    override init() {
        super.init()
        centralManager = CBCentralManager(delegate: self, queue: .main)
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            statusMessage = "Bluetooth พร้อมใช้งาน"
            tryAutoReconnect()
        } else {
            isConnected = false
            isScanning = false
            statusMessage = "กรุณาเปิด Bluetooth บน iPhone"
        }
    }

    private func tryAutoReconnect() {
        if let uuidStr = UserDefaults.standard.string(forKey: savedWatchKey),
           let uuid = UUID(uuidString: uuidStr) {
            let known = centralManager.retrievePeripherals(withIdentifiers: [uuid])
            if let first = known.first {
                connect(to: first)
                return
            }
        }
    }

    func startScan() {
        guard centralManager.state == .poweredOn else {
            statusMessage = "Bluetooth ยังไม่เปิด"
            return
        }
        discoveredPeripherals.removeAll()

        let systemConnected = centralManager.retrieveConnectedPeripherals(withServices: knownLookupServices)
        for p in systemConnected where !discoveredPeripherals.contains(where: { $0.identifier == p.identifier }) {
            discoveredPeripherals.append(p)
        }

        isScanning = true
        statusMessage = "กำลังสแกนหานาฬิกา..."
        centralManager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])

        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self = self, self.isScanning else { return }
            self.stopScan()
        }
    }

    func stopScan() {
        centralManager.stopScan()
        isScanning = false
        if !isConnected {
            statusMessage = discoveredPeripherals.isEmpty
                ? "ไม่พบอุปกรณ์ ลองปิดแอป Laxasfit เดิมชั่วคราวแล้วสแกนใหม่"
                : "แตะเลือกนาฬิกาจากรายการด้านล่าง"
        }
    }

    func connect(to peripheral: CBPeripheral) {
        stopScan()
        targetPeripheral = peripheral
        writeCharacteristic = nil
        allWritableChars.removeAll()
        foundItems.removeAll()
        hasRunHandshake = false
        statusMessage = "กำลังเชื่อมต่อ \(peripheral.name ?? "Watch")..."
        centralManager.connect(peripheral, options: nil)
    }

    func disconnect() {
        UserDefaults.standard.removeObject(forKey: savedWatchKey)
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
        statusMessage = "เชื่อมต่อแล้ว กำลังค้นหาช่องสัญญาณ..."
        UserDefaults.standard.set(peripheral.identifier.uuidString, forKey: savedWatchKey)

        peripheral.delegate = self
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        isConnected = false
        writeCharacteristic = nil
        hasRunHandshake = false
        statusMessage = "ตัดการเชื่อมต่อแล้ว"
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let services = peripheral.services else { return }
        for service in services {
            peripheral.discoverCharacteristics(nil, for: service)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard let chars = service.characteristics else { return }
        let sUUID = service.uuid.uuidString.uppercased()

        for char in chars {
            let cUUID = char.uuid.uuidString.uppercased()
            let canWrite = char.properties.contains(.write) || char.properties.contains(.writeWithoutResponse)
            let canNotify = char.properties.contains(.notify) || char.properties.contains(.indicate)

            if canNotify {
                peripheral.setNotifyValue(true, for: char)
            }
            if canWrite {
                allWritableChars.append(char)
                foundItems.append("S:\(sUUID.prefix(8)) -> W:\(cUUID.prefix(8))")
            }
        }

        selectBestWriteChannel()
        debugLog = foundItems.isEmpty ? "ยังไม่พบช่อง Write" : "ช่องที่พบ: " + foundItems.joined(separator: " | ")

        if let chosen = writeCharacteristic, !hasRunHandshake {
            hasRunHandshake = true
            statusMessage = "จับช่อง \(chosen.uuid.uuidString.prefix(8)) สำเร็จ กำลังจับคู่..."
            runHandshake()
        }
    }

    private func selectBestWriteChannel() {
        let priorityOrder: [(String, WatchProtocolMode)] = [
            ("6E400002-B5A3-F393-E0A9-E50E24DCCA9D", .cdFitPro),
            ("6E400002-B5A3-F393-E0A9-E50E24DCCA9F", .dfLaxasfit),
            ("FF02", .dfLaxasfit),
            ("6E400002-B5A3-F393-E0A9-E50E24DCCA9E", .cdFitPro),
            ("FFF2", .cdFitPro),
            ("FFE1", .cdFitPro)
        ]

        for (uuidPrefix, mode) in priorityOrder {
            if let match = allWritableChars.first(where: { $0.uuid.uuidString.uppercased().hasPrefix(uuidPrefix) }) {
                writeCharacteristic = match
                protocolMode = mode
                return
            }
        }

        if let nonOTA = allWritableChars.first(where: { !$0.uuid.uuidString.uppercased().hasPrefix("AE0") }) {
            writeCharacteristic = nonOTA
            protocolMode = .cdFitPro
        } else if let fallback = allWritableChars.first {
            writeCharacteristic = fallback
            protocolMode = .cdFitPro
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        let bytes = Array(data)
        let hexPreview = bytes.prefix(10).map { String(format: "%02X", $0) }.joined(separator: " ")
        debugLog = "ตอบกลับจาก \(characteristic.uuid.uuidString.prefix(6)): \(hexPreview)"

        if bytes.count >= 6,
           let header = bytes.first,
           let cmdGroup = bytes.dropFirst(3).first,
           let needAck = bytes.dropFirst(4).first,
           let subCmd = bytes.dropFirst(5).first {
            if header == 0xCD && needAck != 0x00 {
                let ack: [UInt8] = [0xDC, 0x00, 0x05, cmdGroup, 0x00, subCmd, 0x00, 0x01, 0x00]
                sendRawPacket(Data(ack))
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error = error {
            debugLog = "เขียนข้อมูลติดสิทธิ์: \(error.localizedDescription)"
        }
    }

    // MARK: - Packet Builders (OpenWatch 0xCD & Laxasfit 0xDF)

    private func makeCDFrame(cmdGroup: UInt8, subCmd: UInt8, payload: [UInt8] = []) -> Data {
        let innerLen = 5 + payload.count
        var bytes: [UInt8] = [
            0xCD,
            UInt8((innerLen >> 8) & 0xFF),
            UInt8(innerLen & 0xFF),
            cmdGroup,
            0x01,
            subCmd,
            UInt8((payload.count >> 8) & 0xFF),
            UInt8(payload.count & 0xFF)
        ]
        bytes.append(contentsOf: payload)
        return Data(bytes)
    }

    private func makeDFFrame(cmdGroup: UInt8, subCmd: UInt8, payload: [UInt8] = []) -> Data {
        let innerLen = 5 + payload.count
        var body: [UInt8] = [
            cmdGroup,
            0x01,
            subCmd,
            UInt8((payload.count >> 8) & 0xFF),
            UInt8(payload.count & 0xFF)
        ]
        body.append(contentsOf: payload)
        let lenHi = UInt8((innerLen >> 8) & 0xFF)
        let lenLo = UInt8(innerLen & 0xFF)
        var sum: Int = 0xDF + Int(lenHi) + Int(lenLo)
        for b in body { sum += Int(b) }
        let cksum = UInt8(sum & 0xFF)

        var packet: [UInt8] = [0xDF, lenHi, lenLo, cksum]
        packet.append(contentsOf: body)
        return Data(packet)
    }

    private func buildCommand(cmdGroup: UInt8, subCmd: UInt8, payload: [UInt8]) -> Data {
        switch protocolMode {
        case .cdFitPro:
            return makeCDFrame(cmdGroup: cmdGroup, subCmd: subCmd, payload: payload)
        case .dfLaxasfit:
            return makeDFFrame(cmdGroup: cmdGroup, subCmd: subCmd, payload: payload)
        }
    }

    private func runHandshake() {
        // 1. คำสั่ง Pair นำร่อง (สำคัญมากก่อนสั่งสั่นหรือส่งแจ้งเตือน)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self = self else { return }
            let pairPkt = self.buildCommand(cmdGroup: 0x12, subCmd: 0x0A, payload: [0x02])
            self.sendRawPacket(pairPkt)
        }
        // 2. ซิงก์เวลาปัจจุบัน (ค.ศ.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self = self else { return }
            self.syncTime()
        }
        // 3. เปิดหมวดหมู่รับแจ้งเตือน 11 ช่องตามสเปก LaxaFit
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self else { return }
            let enableFlags = Array(repeating: UInt8(0x01), count: 11)
            self.sendRawPacket(self.buildCommand(cmdGroup: 0x12, subCmd: 0x07, payload: enableFlags))
            self.statusMessage = "พร้อมส่งคำสั่ง BLE เข้านาฬิกาแล้ว!"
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
        sendRawPacket(buildCommand(cmdGroup: 0x12, subCmd: 0x01, payload: payload))
    }

    func findWatch() {
        sendRawPacket(buildCommand(cmdGroup: 0x12, subCmd: 0x0B, payload: [0x01]))
        statusMessage = "ส่งคำสั่งสั่นผ่านช่อง \(writeCharacteristic?.uuid.uuidString.prefix(8) ?? "-") แล้ว"

        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self = self, self.isConnected else { return }
            self.sendRawPacket(self.buildCommand(cmdGroup: 0x12, subCmd: 0x0B, payload: [0x00]))
        }
    }

    func sendStepNotification(steps: Int, distanceKm: Double) {
        let text = String(format: "H9 Steps: %d ก้าว (%.2f กม.)", steps, distanceKm)
        let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let textBytes = utf8Truncated(cleanText, maxBytes: 90)

        // Prefix 3 ไบต์ตามโค้ดจริงของ OpenWatch: iconCode=0x01 (SMS), 0x00, 0x00
        var payload: [UInt8] = [0x01, 0x00, 0x00]
        payload.append(contentsOf: textBytes)

        sendRawPacket(buildCommand(cmdGroup: 0x12, subCmd: 0x12, payload: payload))
        statusMessage = "ยิง BLE ไปแล้ว: \(cleanText)"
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
            statusMessage = "ยังไม่พบช่องส่งข้อมูลของนาฬิกา"
            return
        }

        let useWithResponse = char.properties.contains(.write) && !char.properties.contains(.writeWithoutResponse)
        let writeType: CBCharacteristicWriteType = useWithResponse ? .withResponse : .withoutResponse
        let maxLen = peripheral.maximumWriteValueLength(for: writeType)
        let chunkSize = max(20, min(maxLen, 180))

        let bytes = Array(data)
        var startIdx = 0
        var chunkIndex = 0

        while startIdx < bytes.count {
            let endIdx = min(startIdx + chunkSize, bytes.count)
            let chunk = Data(bytes[startIdx..<endIdx])
            let delay = Double(chunkIndex) * 0.04
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                peripheral.writeValue(chunk, for: char, type: writeType)
            }
            startIdx = endIdx
            chunkIndex += 1
        }
    }
}
