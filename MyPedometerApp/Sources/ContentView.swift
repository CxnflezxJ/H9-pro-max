import SwiftUI

struct ContentView: View {
    @StateObject private var pedometer = PedometerManager()
    private let dailyGoal = 8000

    var body: some View {
        NavigationView {
            VStack(spacing: 24) {
                VStack(spacing: 8) {
                    Text("ก้าวเดินวันนี้")
                        .font(.headline)
                        .foregroundColor(.secondary)

                    Text("\(pedometer.steps)")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .foregroundColor(.blue)

                    Text("เป้าหมาย \(dailyGoal) ก้าว")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }

                ProgressView(value: min(Double(pedometer.steps), Double(dailyGoal)), total: Double(dailyGoal))
                    .progressViewStyle(LinearProgressViewStyle(tint: .blue))
                    .padding(.horizontal, 32)

                HStack(spacing: 30) {
                    VStack {
                        Text(String(format: "%.2f กม.", pedometer.distanceMeters / 1000))
                            .font(.title3.bold())
                        Text("ระยะทาง")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()
                .background(Color(.secondarySystemBackground))
                .cornerRadius(12)

                Text(pedometer.statusMessage)
                    .font(.footnote)
                    .foregroundColor(.secondary)

                Spacer()
            }
            .padding(.top, 40)
            .navigationTitle("My Watch Steps")
            .onAppear {
                pedometer.startTracking()
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
