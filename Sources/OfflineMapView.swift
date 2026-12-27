import SwiftUI
import MapKit
import UIKit

class DiskCachedTileOverlay: MKTileOverlay {
    static var cacheFolder: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let folder = docs.appendingPathComponent("MapTiles", isDirectory: true)
        if !FileManager.default.fileExists(atPath: folder.path) {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return folder
    }

    static func tileFileURL(z: Int, x: Int, y: Int) -> URL {
        cacheFolder.appendingPathComponent("\(z)_\(x)_\(y).png")
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let localURL = Self.tileFileURL(z: path.z, x: path.x, y: path.y)

        // 1. อ่านไฟล์แผนที่จากความจำเครื่องทันที (ทำงานได้แม้อยู่ในโหมดเครื่องบิน/ปิดเน็ต)
        if let cached = try? Data(contentsOf: localURL), !cached.isEmpty {
            result(cached, nil)
            return
        }

        // 2. ถ้าต่อเน็ตอยู่จะโหลดและเซฟเก็บอัตโนมัติ แต่ถ้าปิดเน็ตจะวาดตารางพิกัดออฟไลน์ให้ทันที
        guard let url = URL(string: "https://tile.openstreetmap.org/\(path.z)/\(path.x)/\(path.y).png") else {
            result(Self.makeOfflineGridTile(), nil)
            return
        }

        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.setValue("H9StepsTracker/2.0 (iOS Offline Personal Map)", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: req) { data, resp, _ in
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let valid = data, !valid.isEmpty {
                try? valid.write(to: localURL, options: .atomic)
                result(valid, nil)
            } else {
                result(Self.makeOfflineGridTile(), nil)
            }
        }.resume()
    }

    private static func makeOfflineGridTile() -> Data? {
        let size = CGSize(width: 256, height: 256)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            UIColor(red: 0.94, green: 0.96, blue: 0.98, alpha: 1.0).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))

            UIColor(red: 0.83, green: 0.86, blue: 0.90, alpha: 1.0).setStroke()
            let cg = ctx.cgContext
            cg.setLineWidth(1.0)
            for pos in stride(from: 0, through: 256, by: 64) {
                let p = CGFloat(pos)
                cg.move(to: CGPoint(x: p, y: 0))
                cg.addLine(to: CGPoint(x: p, y: 256))
                cg.move(to: CGPoint(x: 0, y: p))
                cg.addLine(to: CGPoint(x: 256, y: p))
            }
            cg.strokePath()
        }
        return image.pngData()
    }
}

struct OfflineMapView: UIViewRepresentable {
    let currentCoordinate: CLLocationCoordinate2D?
    let activePoints: [RoutePoint]
    let selectedSession: WalkSession?
    let useOfflineTiles: Bool
    let cameraTrigger: Int
    let tileReloadTrigger: Int

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> MKMapView {
        let mapView = MKMapView(frame: .zero)
        mapView.delegate = context.coordinator
        mapView.showsUserLocation = true
        mapView.showsCompass = true
        mapView.showsScale = true
        return mapView
    }

    func updateUIView(_ mapView: MKMapView, context: Context) {
        let coord = context.coordinator

        // 1. จัดการเลเยอร์แผนที่ออฟไลน์
        if coord.lastOfflineFlag != useOfflineTiles || coord.lastTileReload != tileReloadTrigger {
            coord.lastOfflineFlag = useOfflineTiles
            coord.lastTileReload = tileReloadTrigger

            let oldTiles = mapView.overlays.filter { $0 is MKTileOverlay }
            mapView.removeOverlays(oldTiles)

            if useOfflineTiles {
                let tileOverlay = DiskCachedTileOverlay(urlTemplate: nil)
                tileOverlay.canReplaceMapContent = true
                mapView.addOverlay(tileOverlay, level: .aboveRoads)
            }
        }

        // 2. วาดเส้นทางเดิน (ทั้งเส้นทางสด หรือประวัติเส้นทางที่เลือกดู)
        let displayPoints = selectedSession?.points ?? activePoints
        let sessionID = selectedSession?.id

        if coord.lastPointCount != displayPoints.count || coord.lastSessionID != sessionID {
            coord.lastPointCount = displayPoints.count
            coord.lastSessionID = sessionID

            let oldLines = mapView.overlays.filter { $0 is MKPolyline }
            mapView.removeOverlays(oldLines)
            mapView.removeAnnotations(mapView.annotations.filter { !($0 is MKUserLocation) })

            let coords = displayPoints.map { $0.coordinate }
            if let first = coords.first {
                let startPin = MKPointAnnotation()
                startPin.coordinate = first
                startPin.title = "จุดเริ่มต้น"
                mapView.addAnnotation(startPin)
            }
            if selectedSession != nil, coords.count >= 2, let last = coords.last {
                let endPin = MKPointAnnotation()
                endPin.coordinate = last
                endPin.title = "จุดสิ้นสุด"
                mapView.addAnnotation(endPin)
            }
            if coords.count >= 2 {
                let polyline = MKPolyline(coordinates: coords, count: coords.count)
                mapView.addOverlay(polyline, level: .aboveLabels)
            }
        }

        // 3. เลื่อนกล้องเมื่อกดปุ่มตำแหน่งปัจจุบัน หรือเมื่อกดเลือกดูเส้นทางเก่า
        if coord.lastCameraTrigger != cameraTrigger {
            coord.lastCameraTrigger = cameraTrigger

            if let session = selectedSession, session.points.count >= 2 {
                let coords = session.points.map { $0.coordinate }
                let poly = MKPolyline(coordinates: coords, count: coords.count)
                let padding = UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40)
                mapView.setVisibleMapRect(poly.boundingMapRect, edgePadding: padding, animated: true)
            } else if let userLoc = currentCoordinate {
                let region = MKCoordinateRegion(center: userLoc, latitudinalMeters: 800, longitudinalMeters: 800)
                mapView.setRegion(region, animated: true)
            }
        }
    }

    class Coordinator: NSObject, MKMapViewDelegate {
        var lastOfflineFlag: Bool?
        var lastTileReload: Int = -1
        var lastPointCount: Int = -1
        var lastSessionID: UUID?
        var lastCameraTrigger: Int = -1

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tileOverlay = overlay as? MKTileOverlay {
                return MKTileOverlayRenderer(tileOverlay: tileOverlay)
            }
            if let polyline = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: polyline)
                renderer.strokeColor = UIColor.systemBlue
                renderer.lineWidth = 5
                renderer.lineJoin = .round
                renderer.lineCap = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}
