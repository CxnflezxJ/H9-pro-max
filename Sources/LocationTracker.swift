import Foundation
import CoreLocation
import Combine

struct RoutePoint: Codable {
    let lat: Double
    let lon: Double
    let timestamp: Date

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

struct WalkSession: Codable, Identifiable {
    let id: UUID
    let startDate: Date
    let durationSeconds: Int
    let distanceMeters: Double
    let points: [RoutePoint]
}

class LocationTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var isRecording: Bool = false
    @Published var useOfflineTiles: Bool = true
    @Published var currentCoordinate: CLLocationCoordinate2D?
    @Published var activePoints: [RoutePoint] = []
    @Published var currentDistanceMeters: Double = 0
    @Published var elapsedSeconds: Int = 0
    @Published var savedSessions: [WalkSession] = []
    @Published var selectedSession: WalkSession? = nil
    @Published var gpsStatus: String = "พร้อมจับสัญญาณดาวเทียม GPS (ไม่ต้องใช้เน็ต)"
    @Published var tileDownloadStatus: String = "กดโหลดแผนที่ตอนต่อ Wi-Fi เพื่อเก็บไว้ดูตอนปิดเน็ต"
    @Published var isDownloadingTiles: Bool = false
    @Published var cameraTrigger: Int = 0
    @Published var tileReloadTrigger: Int = 0

    var onWalkAlert: ((String) -> Void)?

    private let locationManager = CLLocationManager()
    private var lastAcceptedLocation: CLLocation?
    private var walkStartDate: Date?
    private var timer: Timer?
    private var lastHalfKmNotified: Int = 0
    private var hasCenteredInitially = false

    private var historyFileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("walk_sessions.json")
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 4
        loadSavedSessions()
    }

    func prepareLocation() {
        let status = locationManager.authorizationStatus
        if status == .notDetermined {
            locationManager.requestAlwaysAuthorization()
        } else if status == .authorizedWhenInUse || status == .authorizedAlways {
            locationManager.startUpdatingLocation()
        } else {
            gpsStatus = "กรุณาเปิดสิทธิ์ตำแหน่ง (Location) ในตั้งค่า iPhone"
        }
    }

    func centerOnUser() {
        selectedSession = nil
        locationManager.startUpdatingLocation()
        cameraTrigger += 1
    }

    func startWalk() {
        selectedSession = nil
        activePoints.removeAll()
        currentDistanceMeters = 0
        elapsedSeconds = 0
        lastHalfKmNotified = 0
        lastAcceptedLocation = nil
        walkStartDate = Date()
        isRecording = true

        if let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String],
           modes.contains("location") {
            locationManager.allowsBackgroundLocationUpdates = true
        }
        locationManager.pausesLocationUpdatesAutomatically = false
        locationManager.startUpdatingLocation()
        gpsStatus = "กำลังบันทึกเส้นทางด้วยดาวเทียม GPS (ล็อกจอเดินได้)"

        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            guard let self = self, let start = self.walkStartDate else { return }
            self.elapsedSeconds = Int(Date().timeIntervalSince(start))
        }
    }

    func stopWalk() {
        guard isRecording else { return }
        isRecording = false
        timer?.invalidate()
        timer = nil
        locationManager.allowsBackgroundLocationUpdates = false

        let duration = elapsedSeconds
        let dist = currentDistanceMeters

        if activePoints.count >= 2 || dist >= 10 {
            let session = WalkSession(
                id: UUID(),
                startDate: walkStartDate ?? Date(),
                durationSeconds: duration,
                distanceMeters: dist,
                points: activePoints
            )
            savedSessions.insert(session, at: 0)
            saveSessionsToDisk()
            gpsStatus = String(format: "บันทึกเส้นทางแล้ว %.2f กม.", dist / 1000.0)
            onWalkAlert?(String(format: "จบการเดิน! ระยะทาง %.2f กม. เวลา %@", dist / 1000.0, Self.formatDuration(duration)))
        } else {
            gpsStatus = "หยุดการเดินแล้ว (ระยะทางสั้นเกินไปจึงไม่ได้บันทึก)"
        }
    }

    func deleteSession(_ session: WalkSession) {
        if selectedSession?.id == session.id {
            selectedSession = nil
        }
        savedSessions.removeAll(where: { $0.id == session.id })
        saveSessionsToDisk()
    }

    func viewSession(_ session: WalkSession) {
        selectedSession = session
        cameraTrigger += 1
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        if status == .authorizedAlways || status == .authorizedWhenInUse {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        guard loc.horizontalAccuracy >= 0 && loc.horizontalAccuracy <= 65 else { return }

        currentCoordinate = loc.coordinate
        if !hasCenteredInitially {
            hasCenteredInitially = true
            cameraTrigger += 1
        }

        if !isRecording {
            gpsStatus = String(format: "จับสัญญาณ GPS แล้ว (ความแม่นยำ ±%.0f ม.)", loc.horizontalAccuracy)
            return
        }

        // บันทึกเฉพาะจุดที่สัญญาณดาวเทียมคมชัด (<= 35 เมตร)
        guard loc.horizontalAccuracy <= 35 else { return }

        if let prev = lastAcceptedLocation {
            let delta = loc.distance(from: prev)
            guard delta >= 4.0 else { return }
            currentDistanceMeters += delta
        }

        lastAcceptedLocation = loc
        activePoints.append(RoutePoint(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude, timestamp: loc.timestamp))

        // แจ้งเตือนเข้านาฬิกาทุกระยะ 500 เมตร (0.5 กม.)
        let halfKmCount = Int(currentDistanceMeters / 500.0)
        if halfKmCount >= 1 && halfKmCount > lastHalfKmNotified {
            lastHalfKmNotified = halfKmCount
            let km = currentDistanceMeters / 1000.0
            onWalkAlert?(String(format: "เดินถึง %.2f กม. แล้ว! (เวลา %@)", km, Self.formatDuration(elapsedSeconds)))
        }
    }

    // MARK: - ดาวน์โหลดแผ่นแผนที่รอบตัวเก็บลงเครื่องไว้ดูตอนไม่มีเน็ต

    func downloadOfflineAreaAroundMe() {
        guard !isDownloadingTiles else { return }
        guard let coord = currentCoordinate else {
            tileDownloadStatus = "กำลังรอพิกัด GPS ปัจจุบัน กรุณารอสักครู่แล้วกดอีกครั้ง..."
            locationManager.startUpdatingLocation()
            return
        }

        var tilesToFetch: [(Int, Int, Int)] = []
        let zoomConfigs: [(Int, Int)] = [(13, 1), (14, 2), (15, 2), (16, 2)]

        for (zoom, radius) in zoomConfigs {
            let center = Self.latLonToTile(lat: coord.latitude, lon: coord.longitude, zoom: zoom)
            for dx in (-radius)...radius {
                for dy in (-radius)...radius {
                    tilesToFetch.append((zoom, center.x + dx, center.y + dy))
                }
            }
        }

        isDownloadingTiles = true
        downloadNextTile(list: tilesToFetch, index: 0, savedCount: 0)
    }

    private func downloadNextTile(list: [(Int, Int, Int)], index: Int, savedCount: Int) {
        if index >= list.count {
            DispatchQueue.main.async {
                self.isDownloadingTiles = false
                self.tileDownloadStatus = "โหลดแผนที่รอบตัวครบ \(list.count) บล็อกแล้ว! ปิดเน็ตเดินได้เลย"
                self.tileReloadTrigger += 1
            }
            return
        }

        let item = list[index]
        let fileURL = DiskCachedTileOverlay.tileFileURL(z: item.0, x: item.1, y: item.2)

        DispatchQueue.main.async {
            self.tileDownloadStatus = "กำลังโหลดแผนที่ออฟไลน์ \(index + 1)/\(list.count)..."
        }

        if FileManager.default.fileExists(atPath: fileURL.path) {
            downloadNextTile(list: list, index: index + 1, savedCount: savedCount + 1)
            return
        }

        guard let url = URL(string: "https://tile.openstreetmap.org/\(item.0)/\(item.1)/\(item.2).png") else {
            downloadNextTile(list: list, index: index + 1, savedCount: savedCount)
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        req.setValue("H9StepsTracker/2.0 (iOS Offline Personal Map)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            var nextSaved = savedCount
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let valid = data, !valid.isEmpty {
                try? valid.write(to: fileURL, options: .atomic)
                nextSaved += 1
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.07) {
                self?.downloadNextTile(list: list, index: index + 1, savedCount: nextSaved)
            }
        }.resume()
    }

    private static func latLonToTile(lat: Double, lon: Double, zoom: Int) -> (x: Int, y: Int) {
        let n = pow(2.0, Double(zoom))
        let x = Int(floor((lon + 180.0) / 360.0 * n))
        let latRad = lat * .pi / 180.0
        let y = Int(floor((1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * n))
        return (x, y)
    }

    // MARK: - จัดเก็บประวัติเส้นทางลงเครื่อง (JSON ออฟไลน์)

    private func saveSessionsToDisk() {
        if let data = try? JSONEncoder().encode(savedSessions) {
            try? data.write(to: historyFileURL, options: .atomic)
        }
    }

    private func loadSavedSessions() {
        if let data = try? Data(contentsOf: historyFileURL),
           let decoded = try? JSONDecoder().decode([WalkSession].self, from: data) {
            savedSessions = decoded
        }
    }

    static func formatDuration(_ totalSeconds: Int) -> String {
        let hrs = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60
        if hrs > 0 {
            return String(format: "%d:%02d:%02d", hrs, mins, secs)
        }
        return String(format: "%02d:%02d", mins, secs)
    }
}
