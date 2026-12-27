import Foundation
import CoreMotion

@MainActor
class PedometerManager: ObservableObject {
    @Published var steps: Int = 0
    @Published var distanceMeters: Double = 0
    @Published var statusMessage: String = "กำลังเชื่อมต่อเซ็นเซอร์..."

    private let pedometer = CMPedometer()

    func startTracking() {
        guard CMPedometer.isStepCountingAvailable() else {
            statusMessage = "อุปกรณ์นี้ไม่รองรับการนับก้าว"
            return
        }

        let startOfDay = Calendar.current.startOfDay(for: Date())
        statusMessage = "กำลังนับก้าวจาก iPhone"

        // ดึงข้อมูลสะสมตั้งแต่เที่ยงคืน
        pedometer.queryPedometerData(from: startOfDay, to: Date()) { [weak self] data, error in
            Task { @MainActor in
                if let error = error {
                    self?.statusMessage = "ไม่ได้รับสิทธิ์: \(error.localizedDescription)"
                    return
                }
                if let data = data {
                    self?.steps = data.numberOfSteps.intValue
                    self?.distanceMeters = data.distance?.doubleValue ?? 0
                }
            }
        }

        // อัปเดตแบบเรียลไทม์เมื่อเดิน
        pedometer.startUpdates(from: startOfDay) { [weak self] data, error in
            Task { @MainActor in
                if let data = data {
                    self?.steps = data.numberOfSteps.intValue
                    self?.distanceMeters = data.distance?.doubleValue ?? 0
                }
            }
        }
    }
}
