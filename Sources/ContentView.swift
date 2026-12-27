import SwiftUI

struct ContentView: View {
    @StateObject private var pedometer = PedometerManager()
    @StateObject private var tracker = LocationTracker()
    private let dailyGoal = 8000
    private let stepChoices: [Int] = Array(arrayLiteral: 500, 1000, 2000)

    var body: some View {
        TabView {
            stepsTab
                .tabItem {
                    Label("ก้าวเดิน & นาฬิกา", systemImage: "figure.walk")
                }

            mapTab
                .tabItem {
                    Label("แผนที่ออฟไลน์", systemImage: "map.fill")
                }
        }
        .onAppear {
            pedometer.requestNotificationPermission()
            pedometer.startTracking()
            tracker.prepareLocation()
            tracker.onWalkAlert = { message in
                pedometer.sendWatchAlert(title: "แผนที่เดิน H9", body: message, delaySeconds: 1.0)
            }
        }
    }

    // MARK: - แท็บที่ 1: ก้าวเดิน กราฟ 7 วัน และแจ้งเตือนนาฬิกา
    private var stepsTab: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    // แถบเช็กอายุแอป 7 วันของ Sideloadly
                    HStack {
                        Image(systemName: pedometer.daysRemaining <= 2 ? "exclamationmark.triangle.fill" : "checkmark.shield.fill")
                            .foregroundColor(pedometer.daysRemaining <= 2 ? .orange : .green)
                        Text("อายุแอปคงเหลือประมาณ \(pedometer.daysRemaining) วัน (Sideloadly)")
                            .font(.caption.bold())
                        Spacer()
                    }
                    .padding(12)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)

                    // การ์ดยอดก้าวเดินหลัก
                    VStack(spacing: 12) {
                        Text("ก้าวเดินวันนี้ (จากชิป iPhone)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Text("\(pedometer.steps)")
                            .font(.system(size: 56, weight: .bold, design: .rounded))
                            .foregroundColor(.blue)

                        ProgressView(value: min(Double(pedometer.steps), Double(dailyGoal)), total: Double(dailyGoal))
                            .progressViewStyle(LinearProgressViewStyle(tint: .blue))
                            .padding(.horizontal, 12)

                        HStack(spacing: 18) {
                            Label(String(format: "%.2f กม.", pedometer.distanceMeters / 1000.0), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                            Label("\(pedometer.caloriesBurned) kcal", systemImage: "flame.fill")
                            Label("\(pedometer.floorsAscended) ชั้น", systemImage: "stairs")
                        }
                        .font(.caption.bold())
                        .foregroundColor(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(16)

                    // กราฟแท่งย้อนหลัง 7 วัน (ออฟไลน์)
                    if !pedometer.weeklySteps.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("สถิติย้อนหลัง 7 วัน")
                                .font(.headline)

                            let maxStep = max(dailyGoal, pedometer.weeklySteps.map { $0.steps }.max() ?? dailyGoal)
                            HStack(alignment: .bottom, spacing: 10) {
                                ForEach(pedometer.weeklySteps) { item in
                                    VStack(spacing: 6) {
                                        Text("\(item.steps / 1000)k")
                                            .font(.system(size: 9))
                                            .foregroundColor(.secondary)

                                        RoundedRectangle(cornerRadius: 6)
                                            .fill(item.steps >= dailyGoal ? Color.green : Color.blue)
                                            .frame(height: max(8, CGFloat(item.steps) / CGFloat(maxStep) * 90))

                                        Text(item.dayLabel)
                                            .font(.caption2)
                                            .foregroundColor(.primary)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                            }
                            .frame(height: 130, alignment: .bottom)
                        }
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(16)
                    }

                    // การ์ดตั้งค่าแจ้งเตือนเข้านาฬิกา H9 Pro Max
                    VStack(alignment: .leading, spacing: 12) {
                        Text("ส่งแจ้งเตือนเข้าจอ H9 Pro Max")
                            .font(.headline)

                        Toggle("ส่งเข้านาฬิกาอัตโนมัติเมื่อเดินครบทุกระยะ", isOn: $pedometer.autoSyncSteps)
                            .font(.subheadline)

                        VStack(alignment: .leading, spacing: 6) {
                            Text("แจ้งเตือนทุกๆ กี่ก้าว:")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Picker("ระยะก้าว", selection: $pedometer.stepInterval) {
                                ForEach(stepChoices, id: \.self) { val in
                                    Text("\(val) ก้าว").tag(val)
                                }
                            }
                            .pickerStyle(SegmentedPickerStyle())
                        }

                        Button(action: { pedometer.sendCurrentStepTest() }) {
                            Text("ทดสอบส่งเข้านาฬิกา (กดแล้วล็อกจอใน 3 วิ)")
                                .bold()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(Color.green)
                                .foregroundColor(.white)
                                .cornerRadius(10)
                        }

                        Text(pedometer.notifyStatus)
                            .font(.caption)
                            .foregroundColor(.blue)
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(16)
                }
                .padding()
            }
            .navigationTitle("H9 Steps")
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    // MARK: - แท็บที่ 2: แผนที่เดินออฟไลน์ & บันทึกเส้นทาง GPS
    private var mapTab: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 14) {
                    ZStack(alignment: .topTrailing) {
                        OfflineMapView(
                            currentCoordinate: tracker.currentCoordinate,
                            activePoints: tracker.activePoints,
                            selectedSession: tracker.selectedSession,
                            useOfflineTiles: tracker.useOfflineTiles,
                            cameraTrigger: tracker.cameraTrigger,
                            tileReloadTrigger: tracker.tileReloadTrigger
                        )
                        .frame(height: 300)
                        .cornerRadius(16)

                        Button(action: { tracker.centerOnUser() }) {
                            Image(systemName: "location.fill")
                                .padding(10)
                                .background(Color(.systemBackground).opacity(0.92))
                                .clipShape(Circle())
                                .shadow(radius: 3)
                        }
                        .padding(10)
                    }

                    if let viewing = tracker.selectedSession {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("กำลังดูเส้นทางย้อนหลัง: \(String(format: "%.2f กม.", viewing.distanceMeters / 1000.0))")
                                    .font(.subheadline.bold())
                                Text("ใช้เวลาเดิน \(LocationTracker.formatDuration(viewing.durationSeconds))")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Button("กลับสู่แผนที่สด") {
                                tracker.centerOnUser()
                            }
                            .font(.caption.bold())
                        }
                        .padding(12)
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)
                    }

                    // แผงตัวเลขสดขณะเดิน (ระยะทาง เวลา ความเร็ว)
                    HStack {
                        statBox(title: "ระยะทางรอบนี้", value: String(format: "%.2f กม.", tracker.currentDistanceMeters / 1000.0))
                        Divider().frame(height: 36)
                        statBox(title: "เวลาเดิน", value: LocationTracker.formatDuration(tracker.elapsedSeconds))
                        Divider().frame(height: 36)
                        let speedKmh = tracker.elapsedSeconds > 5
                            ? (tracker.currentDistanceMeters / Double(tracker.elapsedSeconds)) * 3.6
                            : 0.0
                        statBox(title: "ความเร็ว", value: String(format: "%.1f กม./ชม.", speedKmh))
                    }
                    .padding(.vertical, 10)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(14)

                    // ปุ่มเริ่ม / หยุดบันทึกเส้นทางเดิน
                    Button(action: {
                        if tracker.isRecording {
                            tracker.stopWalk()
                        } else {
                            tracker.startWalk()
                        }
                    }) {
                        HStack {
                            Image(systemName: tracker.isRecording ? "stop.circle.fill" : "play.circle.fill")
                            Text(tracker.isRecording ? "หยุดเดินและบันทึกเส้นทาง" : "เริ่มบันทึกเส้นทางเดิน (ไม่ต้องใช้เน็ต)")
                                .bold()
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(tracker.isRecording ? Color.red : Color.blue)
                        .foregroundColor(.white)
                        .cornerRadius(12)
                    }

                    Text(tracker.gpsStatus)
                        .font(.caption)
                        .foregroundColor(.secondary)

                    // กล่องตั้งค่าโหลดแผนที่ออฟไลน์เก็บในเครื่อง
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle("ใช้โหมดแผนที่ออฟไลน์ (ดึงภาพแผนที่จากความจำเครื่อง)", isOn: $tracker.useOfflineTiles)
                            .font(.subheadline)

                        Button(action: { tracker.downloadOfflineAreaAroundMe() }) {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill")
                                Text(tracker.isDownloadingTiles ? "กำลังโหลดแผนที่ลงเครื่อง..." : "โหลดแผนที่รอบตัวเก็บไว้ออฟไลน์ (~3-5 กม.)")
                                    .font(.subheadline.bold())
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(Color(.tertiarySystemFill))
                            .cornerRadius(10)
                        }
                        .disabled(tracker.isDownloadingTiles)

                        Text(tracker.tileDownloadStatus)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(14)

                    // รายการประวัติเส้นทางเดินที่บันทึกไว้
                    if !tracker.savedSessions.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("ประวัติเส้นทางเดินของคุณ")
                                .font(.headline)

                            ForEach(tracker.savedSessions) { item in
                                HStack {
                                    Button(action: { tracker.viewSession(item) }) {
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(String(format: "ระยะทาง %.2f กม. (%@)", item.distanceMeters / 1000.0, LocationTracker.formatDuration(item.durationSeconds)))
                                                .font(.subheadline.bold())
                                                .foregroundColor(.primary)
                                            Text(Self.formatDate(item.startDate))
                                                .font(.caption2)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                    Spacer()
                                    Button(action: { tracker.deleteSession(item) }) {
                                        Image(systemName: "trash")
                                            .foregroundColor(.red)
                                            .padding(6)
                                    }
                                }
                                Divider()
                            }
                        }
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(14)
                    }
                }
                .padding()
            }
            .navigationTitle("แผนที่เดินออฟไลน์")
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func statBox(title: String, value: String) -> some View {
        VStack(spacing: 4) {
            Text(title)
                .font(.caption2)
                .foregroundColor(.secondary)
            Text(value)
                .font(.subheadline.bold())
        }
        .frame(maxWidth: .infinity)
    }

    private static func formatDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.dateFormat = "d MMM yyyy HH:mm น."
        return f.string(from: date)
    }
}
