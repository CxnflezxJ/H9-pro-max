import Foundation
import CoreMotion
import Combine

class PedometerManager: ObservableObject {
    @Published var steps: Int = 0
    @Published var distanceMeters: Double = 0
    @Published var statusMessage: String = "กำลังเชื่อมต่อเซ็นเซอร์..."
    @Published var autoSyncEvery1000: Bool = true

    var onMilestoneReached: ((Int, Double) -> Void)?
    private var lastNotifiedMilestone: Int = 0
    private let pedometer = CMPedometer()

    func startTracking() {
        guard CMPedometer.isStepCountingAvailable() else {
            DispatchQueue.main.async {
                self.statusMessage = "อุปกรณ์นี้ไม่รองรับการนับก้าว"
            }
            return
        }

        let startOfDay = Calendar.current.startOfDay(for: Date())
        DispatchQueue.main.async {
            self.statusMessage = "กำลังนับก้าวจากชิป iPhone"
        }

        pedometer.queryPedometerData(from: startOfDay, to: Date()) { [weak self] data, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error {
                    self.statusMessage = "กรุณาอนุญาตสิทธิ์ Motion (\(error.localizedDescription))"
                    return
                }
                if let data = data {
                    let currentSteps = data.numberOfSteps.intValue
                    let currentDist = data.distance?.doubleValue ?? 0
                    self.steps = currentSteps
                    self.distanceMeters = currentDist
                    self.lastNotifiedMilestone = (currentSteps / 1000) * 1000
                }
            }
        }

        pedometer.startUpdates(from: startOfDay) { [weak self] data, _ in
            DispatchQueue.main.async {
                guard let self = self, let data = data else { return }
                let currentSteps = data.numberOfSteps.intValue
                let currentDist = data.distance?.doubleValue ?? 0
                self.steps = currentSteps
                self.distanceMeters = currentDist

                let milestone = (currentSteps / 1000) * 1000
                if self.autoSyncEvery1000 && milestone >= 1000 && milestone > self.lastNotifiedMilestone {
                    self.lastNotifiedMilestone = milestone
                    self.onMilestoneReached?(currentSteps, currentDist)
                }
            }
        }
    }
}
