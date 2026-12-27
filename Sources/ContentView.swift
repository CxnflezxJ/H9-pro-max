import SwiftUI

struct ContentView: View {
    @StateObject private var pedometer = PedometerManager()
    @StateObject private var ble = BLEManager()
    private let dailyGoal = 8000

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 18) {
                    // 1. การ์ดก้าวเดินจาก iPhone
                    VStack(spacing: 10) {
                        Text("ก้าวเดินวันนี้ (จากชิป iPhone)")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Text("\(pedometer.steps)")
                            .font(.system(size: 56, weight: .bold, design: .rounded))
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

                    // 2. โหมดแจ้งเตือนผ่านระบบ iOS (ANCS - แนะนำที่สุด)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("วิธีที่ 1: ส่งผ่านแจ้งเตือนระบบ iOS (แนะนำ)")
                            .font(.headline)

                        Text("ใช้คู่กับแอป Laxasfit เดิมได้เลย (เปิด 'แชร์การแจ้งเตือนของระบบ' ใน Bluetooth iPhone และเปิดแจ้งเตือนแอปอื่นใน Laxasfit)")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Toggle("ส่งเข้านาฬิกาอัตโนมัติทุก 1,000 ก้าว", isOn: $pedometer.autoSyncEvery1000)
                            .font(.subheadline)

                        Button(action: {
                            pedometer.sendIOSNotification(delaySeconds: 3.0)
                        }) {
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

                    // 3. โหมดยิงคำสั่ง BLE โดยตรง + Inspector
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Circle()
                                .fill(ble.isConnected ? Color.green : Color.orange)
                                .frame(width: 10, height: 10)
                            Text(ble.isConnected ? "BLE ตรง: \(ble.connectedName)" : "วิธีที่ 2: เชื่อมต่อ BLE โดยตรง")
                                .font(.headline)
                            Spacer()
                        }

                        Text(ble.statusMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Text(ble.debugLog)
                            .font(.system(size: 11, design: .monospaced))
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(.tertiarySystemBackground))
                            .cornerRadius(8)

                        if ble.isConnected {
                            Button(action: {
                                ble.sendStepNotification(steps: pedometer.steps, distanceKm: pedometer.distanceMeters / 1000)
                            }) {
                                Text("ยิงข้อความก้าวเดินผ่าน BLE ตอนนี้")
                                    .bold()
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(Color.blue)
                                    .foregroundColor(.white)
                                    .cornerRadius(10)
                            }

                            HStack(spacing: 12) {
                                Button(action: { ble.findWatch() }) {
                                    Text("สั่นทดสอบ BLE")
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
                                Text(ble.isScanning ? "กำลังสแกน..." : "สแกนหาช่องสัญญาณ BLE นาฬิกา")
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
                pedometer.requestNotificationPermission()
                pedometer.startTracking()
                pedometer.onMilestoneReached = { steps, distMeters in
                    if ble.isConnected {
                        ble.sendStepNotification(steps: steps, distanceKm: distMeters / 1000)
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
