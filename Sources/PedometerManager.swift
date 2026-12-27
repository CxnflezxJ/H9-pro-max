import Foundation
import CoreMotion
import Combine
import UserNotifications

struct DailyStepItem: Identifiable {
    let id = UUID()
    let date: Date
    let dayLabel: String
    let steps: Int
}

class PedometerManager: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    @Published var steps: Int = 0
    @Published var distanceMeters: Double = 0
    @Published var floorsAscended: Int = 0
    @Published var caloriesBurned: Int = 0
    @Published var weeklySteps: [DailyStepItem] = []
    @Published var autoSyncSteps: Bool = true
    @Published var stepInterval: Int = 1000
    @Published var statusMessage: String = "กำลังเชื่อมต่อเซ็นเซอร์ iPhone..."
    @Published var notifyStatus: String = "พร้อมส่งแจ้งเตือนเข้านาฬิกา"
    @Published var daysRemaining: Int = 7

    private var lastNotifiedMilestone: Int = 0
    private let pedometer = CMPedometer()

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
        checkAppExpiry()
    }

    func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.notifyStatus = granted
                    ? "ระบบส่งแจ้งเตือนเข้านาฬิกาพร้อมใช้งาน"
                    : "กรุณาเปิดสิทธิ์แจ้งเตือนให้แอป H9 Steps ในตั้งค่า iPhone"
                if granted {
                    self?.scheduleExpiryReminderIfNeeded()
                }
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    // คำนวณวันหมดอายุ 7 วันอัตโนมัติจากวันเวลาที่ Sideloadly ติดตั้งไฟล์แอป
    func checkAppExpiry() {
        let installDate: Date
        if let execURL = Bundle.main.executableURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: execURL.path),
           let modDate = attrs[.modificationDate] as? Date {
            installDate = modDate
        } else {
            installDate = Date()
        }
        let elapsedDays = Calendar.current.dateComponents([.day], from: installDate, to: Date()).day ?? 0
        daysRemaining = max(0, 7 - elapsedDays)
    }

    private func scheduleExpiryReminderIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["sideloadly_expiry_reminder"])

        guard let execURL = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: execURL.path),
              let installDate = attrs[.modificationDate] as? Date,
              let warnDate = Calendar.current.date(byAdding: .day, value: 6, to: installDate),
              warnDate > Date() else { return }

        let content = UNMutableNotificationContent()
        content.title = "เตือนต่ออายุแอป H9 Steps"
        content.body = "แอปเหลืออายุอีก 1 วัน อย่าลืมเปิดคอมต่อ Wi-Fi ให้ Sideloadly ต่ออายุนะครับ"
        content.sound = .default

        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: warnDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let req = UNNotificationRequest(identifier: "sideloadly_expiry_reminder", content: content, trigger: trigger)
        center.add(req, withCompletionHandler: nil)
    }

    func sendWatchAlert(title: String = "H9 Steps", body: String, delaySeconds: TimeInterval = 1.0) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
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
                    self?.notifyStatus = "ส่งเข้านาฬิกาแล้ว: \(body)"
                }
            }
        }
    }

    func sendCurrentStepTest() {
        let distKm = distanceMeters / 1000.0
        let msg = String(format: "ก้าวเดินวันนี้: %d ก้าว (%.2f กม. | %d kcal)", steps, distKm, caloriesBurned)
        sendWatchAlert(body: msg, delaySeconds: 3.0)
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
            self.statusMessage = "นับก้าวแม่นยำจากชิป iPhone (ออฟไลน์)"
        }

        pedometer.queryPedometerData(from: startOfDay, to: Date()) { [weak self] data, error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                if let error = error {
                    self.statusMessage = "กรุณาอนุญาตสิทธิ์ Motion (\(error.localizedDescription))"
                    return
                }
                if let data = data {
                    self.applyPedometerData(data, checkMilestone: false)
                }
            }
        }

        pedometer.startUpdates(from: startOfDay) { [weak self] data, _ in
            DispatchQueue.main.async {
                guard let self = self, let data = data else { return }
                self.applyPedometerData(data, checkMilestone: true)
            }
        }

        loadWeeklyHistory()
    }

    private func applyPedometerData(_ data: CMPedometerData, checkMilestone: Bool) {
        let currentSteps = data.numberOfSteps.intValue
        let currentDist = data.distance?.doubleValue ?? 0
        let floors = data.floorsAscended?.intValue ?? 0

        steps = currentSteps
        distanceMeters = currentDist
        floorsAscended = floors
        caloriesBurned = Int(Double(currentSteps) * 0.04) + (floors * 3)

        let interval = max(100, stepInterval)
        let milestone = (currentSteps / interval) * interval

        if !checkMilestone {
            lastNotifiedMilestone = milestone
        } else if autoSyncSteps && milestone >= interval && milestone > lastNotifiedMilestone {
            lastNotifiedMilestone = milestone
            let distKm = currentDist / 1000.0
            let msg = String(format: "ครบ %d ก้าวแล้ว! (%.2f กม. | %d kcal)", currentSteps, distKm, caloriesBurned)
            sendWatchAlert(body: msg, delaySeconds: 1.0)
        }
    }

    func loadWeeklyHistory() {
        let cal = Calendar.current
        let todayStart = cal.startOfDay(for: Date())
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "th_TH")
        formatter.dateFormat = "E"

        let group = DispatchGroup()
        var tempItems: [DailyStepItem] = []
        let lock = NSLock()

        for offset in 0...6 {
            guard let dayStart = cal.date(byAdding: .day, value: -offset, to: todayStart) else { continue }
            let dayEnd = (offset == 0) ? Date() : (cal.date(byAdding: .day, value: 1, to: dayStart) ?? Date())

            group.enter()
            pedometer.queryPedometerData(from: dayStart, to: dayEnd) { data, _ in
                let count = data?.numberOfSteps.intValue ?? 0
                let label = (offset == 0) ? "วันนี้" : formatter.string(from: dayStart)
                let item = DailyStepItem(date: dayStart, dayLabel: label, steps: count)
                lock.lock()
                tempItems.append(item)
                lock.unlock()
                group.leave()
            }
        }

        group.notify(queue: .main) { [weak self] in
            self?.weeklySteps = tempItems.sorted(by: { $0.date < $1.date })
        }
    }
}
