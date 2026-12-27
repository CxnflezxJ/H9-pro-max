import SwiftUI

struct ContentView: View {
    @StateObject private var pedometer = PedometerManager()
    @StateObject private var ble = BLEManager()
    private let dailyGoal = 8000

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 20) {
                    // การ์ดแสดงจำนวนก้าวเดิน
                    VStack(spacing: 10) {
                        Text("ก้าวเดินวันนี้ (จาก iPhone)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Text("\(pedometer.steps)")
                            .font(.system(size: 60, weight: .bold, design: .rounded))
                            .foregroundColor(.blue)

                        ProgressView(value: min(Double(pedometer.steps), Double(dailyGoal)), total: Double(dailyGoal))
                            .progressViewStyle(LinearProgressViewStyle(tint: .blue))
                            .padding(.horizontal, 16)

                        HStack(spacing: 24) {
                            Label(String(format: "%.2f กม.", pedometer.distanceMeters / 1000), systemImage: "figure.walk")
                            Label("เป้า \(dailyGoal)", systemImage: "flag.fill")
                        }
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                        Text(pedometer.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(16)

                    // ตั้งค่าส่งอัตโนมัติ
                    Toggle("แจ้งเตือนขึ้นนาฬิกาทุก 1,000 ก้าว", isOn: $pedometer.autoSyncEvery1000)
                        .padding()
                        .background(Color(.secondarySystemBackground))
                        .cornerRadius(12)

                    // การ์ดควบคุม Bluetooth นาฬิกา
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Circle()
                                .fill(ble.isConnected ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(ble.isConnected ? "เชื่อมต่อแล้ว: \(ble.connectedName)" : "ยังไม่ได้เชื่อมต่อนาฬิกา")
                                .font(.headline)
                            Spacer()
                        }

                        Text(ble.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)

                        if ble.isConnected {
                            Button(action: {
                                ble.sendStepNotification(steps: pedometer.steps, distanceKm: pedometer.distanceMeters / 1000)
                            }) {
                                Text("ส่งจำนวนก้าวไปนาฬิกาตอนนี้")
                                    .bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }

                            HStack(spacing: 12) {
                                Button(action: { ble.findWatch() }) {
                                    Text("สั่นทดสอบ")
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.tertiarySystemFill))
                                        .cornerRadius(8)
                                }

                                Button(action: { ble.disconnect() }) {
                                    Text("ตัดการเชื่อมต่อ")
                                        .foregroundColor(.red)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 8)
                                        .background(Color(.tertiarySystemFill))
                                        .cornerRadius(8)
                                }
                            }
                        } else {
                            Button(action: { ble.startScan() }) {
                                Text(ble.isScanning ? "กำลังสแกน..." : "สแกนหานาฬิกา H9 Pro Max")
                                    .bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }
                            .disabled(ble.isScanning)

                            if !ble.discoveredPeripherals.isEmpty {
                                Divider()
                                Text("แตะเลือกนาฬิกาเพื่อเชื่อมต่อ:")
                                    .font(.caption.bold())
                                ForEach(ble.discoveredPeripherals, id: \.identifier) { device in
                                    Button(action: { ble.connect(to: device) }) {
                                        HStack {
                                            Image(systemName: "applewatch")
                                            Text(device.name ?? "Unknown")
                                            Spacer()
                                            Text("เชื่อมต่อ")
                                                .font(.caption.bold())
                                                .foregroundColor(.blue)
                                        }
                                        .padding(.vertical, 6)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                }
                            }
                        }
                    }
                    .padding()
                    .frame(maxWidth: .infinity)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(16)
                }
                .padding()
            }
            .navigationTitle("H9 Steps")
            .onAppear {
                pedometer.startTracking()
                pedometer.onMilestoneReached = { steps, distMeters in
                    ble.sendStepNotification(steps: steps, distanceKm: distMeters / 1000)
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
