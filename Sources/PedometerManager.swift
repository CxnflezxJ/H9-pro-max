import Foundation
import CoreMotion
import Combine
import UserNotifications

class PedometerManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var steps: Int = 0
    @Published var distanceMeters: Double = 0
    @Published var statusMessage: String = "กำลังเชื่อมต่อเซ็นเซอร์..."
    @Published var autoSyncEvery1000: Bool = true
    @Published var notifyStatus: String = "พร้อมทดสอบส่งแจ้งเตือนเข้านาฬิกา"

    var onMilestoneReached: ((Int, Double) -> Void)?
    private var lastNotifiedMilestone: Int = 0
    private let pedometer = CMPedometer()

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.notifyStatus = granted
                    ? "เปิดสิทธิ์แจ้งเตือน iOS เรียบร้อยแล้ว"
                    : "กรุณาเปิดสิทธิ์การแจ้งเตือนให้แอป H9 Steps ในตั้งค่า iPhone"
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func sendIOSNotification(delaySeconds: TimeInterval = 3.0) {
        let content = UNMutableNotificationContent()
        content.title = "H9 Steps"
        let distKm = distanceMeters / 1000.0
        content.body = String(format: "ก้าวเดินวันนี้: %d ก้าว (%.2f กม.)", steps, distKm)
        content.sound = .default

        let waitTime = max(0.5, delaySeconds)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: waitTime, repeats: false)
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: trigger)

        UNUserNotificationCenter.current().add(req) { [weak self] error in
            DispatchQueue.main.async {
                if let error = error {
                    self?.notifyStatus = "ส่งแจ้งเตือนไม่สำเร็จ: \(error.localizedDescription)"
                } else if delaySeconds >= 3.0 {
                    self?.notifyStatus = "ตั้งเวลาแล้ว! กดล็อกหน้าจอ iPhone ตอนนี้เลย (อีก 3 วิจะสั่นเข้านาฬิกา)"
                } else {
                    self?.notifyStatus = "ส่งแจ้งเตือนก้าวเดินผ่านระบบ iOS แล้ว"
                }
            }
        }
    }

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
                    self.sendIOSNotification(delaySeconds: 1.0)
                    self.onMilestoneReached?(currentSteps, currentDist)
                }
            }
        }
    }
}
