import Foundation
import CoreLocation

extension Coordinate {
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    var inBerlin: Bool { (52.330...52.687).contains(latitude) && (13.080...13.780).contains(longitude) }
    var validTransitPoint: Bool { CLLocationCoordinate2DIsValid(clCoordinate) && abs(latitude) <= 85 }
}

// C ABI emitted by Blood (RoutivioRadar.h).
@_silgen_name("rv_radar_decode")
func rv_radar_decode(_ p0: UnsafePointer<UInt8>?, _ n: Int,
                     _ out: UnsafeMutablePointer<UInt8>?, _ cap: Int,
                     _ written: UnsafeMutablePointer<UInt64>?,
                     _ err: UnsafeMutablePointer<UInt8>?, _ errCap: Int) -> Int32

struct BenchRequest: Encodable {
    let body: String
    let prefix: String
    let now: Double
    let corners: [Corner]
    struct Corner: Encodable { let latitude: Double; let longitude: Double }
}

struct BR: Decodable {
    let status: String
    let updatedAt: Int?
    let movements: Int
    let vehicles: [BV]
}
struct BV: Decodable {
    let id: String; let line: BL; let direction: String
    let latitude: Double; let longitude: Double
    let nextStopovers: [BS]
    let occupancy: String?; let notices: [String]
}
struct BL: Decodable {
    let id: String; let name: String; let product: String
    let operatorName: String?; let colorHex: String?
}
struct BS: Decodable {
    let id: String; let stopID: String; let name: String
    let latitude: Double?; let longitude: Double?
    let arrivalEpoch: Double?; let plannedArrivalEpoch: Double?
    let departureEpoch: Double?; let plannedDepartureEpoch: Double?
    let arrivalDelay: Int?; let departureDelay: Int?
    let platform: String?; let plannedPlatform: String?
    let occupancy: String?; let notices: [String]; let cancelled: Bool
}

func mapVehicles(_ response: BR) -> [Vehicle] {
    response.vehicles.map { v in
        var service = ServiceInformation()
        service.occupancy = v.occupancy.flatMap { ServiceInformation.Occupancy(rawValue: $0) }
        service.notices = v.notices
        let stops: [Stopover] = v.nextStopovers.map { s in
            var ss = ServiceInformation()
            ss.occupancy = s.occupancy.flatMap { ServiceInformation.Occupancy(rawValue: $0) }
            ss.notices = s.notices
            let point: Coordinate? = (s.latitude != nil && s.longitude != nil) ? Coordinate(latitude: s.latitude!, longitude: s.longitude!) : nil
            return Stopover(id: s.id, stopID: s.stopID, name: s.name, coordinate: point,
                            arrival: s.arrivalEpoch.map { Date(timeIntervalSince1970: $0) },
                            plannedArrival: s.plannedArrivalEpoch.map { Date(timeIntervalSince1970: $0) },
                            departure: s.departureEpoch.map { Date(timeIntervalSince1970: $0) },
                            plannedDeparture: s.plannedDepartureEpoch.map { Date(timeIntervalSince1970: $0) },
                            arrivalDelay: s.arrivalDelay, departureDelay: s.departureDelay,
                            platform: s.platform, service: ss, isCancelled: s.cancelled,
                            plannedPlatform: s.plannedPlatform)
        }
        return Vehicle(id: v.id,
                       line: TransitLine(id: v.line.id, name: v.line.name, product: TransitProduct(apiValue: v.line.product),
                                         operatorName: v.line.operatorName, colorHex: v.line.colorHex),
                       direction: v.direction,
                       coordinate: Coordinate(latitude: v.latitude, longitude: v.longitude),
                       nextStopovers: stops, movementPath: [], service: service)
    }
}

let args = CommandLine.arguments
let samplePath = args.count > 1 ? args[1] : "/tmp/radar-sample.json"
let iterations = args.count > 2 ? (Int(args[2]) ?? 500) : 500
let sample = try String(contentsOfFile: samplePath, encoding: .utf8)
let sampleData = Data(sample.utf8)
let now = 1798280826.0 + 100.0
let cornerCoords = [
    Coordinate(latitude: 52.55, longitude: 13.35),
    Coordinate(latitude: 52.55, longitude: 13.50),
    Coordinate(latitude: 52.45, longitude: 13.50),
    Coordinate(latitude: 52.45, longitude: 13.35),
]
let viewport = RadarViewport(corners: cornerCoords)
let req = BenchRequest(body: sample, prefix: "bvg:", now: now, corners: cornerCoords.map { .init(latitude: $0.latitude, longitude: $0.longitude) })
let reqData = try JSONEncoder().encode(req)
var reqBytes = [UInt8](reqData)
let outCap = 1 << 20
var outBuf = [UInt8](repeating: 0, count: outCap)
var errBuf = [UInt8](repeating: 0, count: 1024)
var written: UInt64 = 0

func bloodCall() -> BR {
    var w: UInt64 = 0
    var rc: Int32 = 0
    reqBytes.withUnsafeBufferPointer { p in
        outBuf.withUnsafeMutableBufferPointer { o in
            errBuf.withUnsafeMutableBufferPointer { e in
                rc = rv_radar_decode(p.baseAddress, p.count, o.baseAddress, o.count, &w, e.baseAddress, e.count)
            }
        }
    }
    precondition(rc == 0, "rv_radar_decode returned \(rc)")
    let text = String(decoding: outBuf[0..<Int(w)], as: UTF8.self)
    return try! JSONDecoder().decode(BR.self, from: Data(text.utf8))
}

func swiftCall() -> [Vehicle] {
    let response = try! JSONDecoder().decode(RadarResponseDTO.self, from: sampleData)
    let vehicles = response.movements.compactMap { $0.vehicle(prefix: "bvg:") }
    return vehicles.filter { viewport.contains($0.coordinate) }
}

// Parity check
let bloodResponse = bloodCall()
let bloodVehicles = mapVehicles(bloodResponse)
let swiftVehicles = swiftCall()
print("parity: swift=\(swiftVehicles.count) blood=\(bloodVehicles.count) status=\(bloodResponse.status) movements=\(bloodResponse.movements)")
precondition(swiftVehicles.count == bloodVehicles.count)
precondition(Set(swiftVehicles.map(\.id)) == Set(bloodVehicles.map(\.id)))
func sameDate(_ a: Date?, _ b: Date?) -> Bool {
    switch (a, b) {
    case (nil, nil): return true
    case let (x?, y?): return abs(x.timeIntervalSince(y)) < 0.000001
    default: return false
    }
}
var dateMismatches = 0
var fieldMismatches = 0
for sv in swiftVehicles {
    guard let bv = bloodVehicles.first(where: { $0.id == sv.id }) else { continue }
    if sv.nextStopovers.count != bv.nextStopovers.count { fieldMismatches += 1 }
    for i in 0..<min(sv.nextStopovers.count, bv.nextStopovers.count) {
        let a = sv.nextStopovers[i], b = bv.nextStopovers[i]
        if a.id != b.id || a.stopID != b.stopID || a.name != b.name
            || a.arrivalDelay != b.arrivalDelay || a.departureDelay != b.departureDelay
            || a.platform != b.platform || a.plannedPlatform != b.plannedPlatform
            || a.isCancelled != b.isCancelled { fieldMismatches += 1 }
        if !sameDate(a.arrival, b.arrival) || !sameDate(a.plannedArrival, b.plannedArrival)
            || !sameDate(a.departure, b.departure) || !sameDate(a.plannedDeparture, b.plannedDeparture) { dateMismatches += 1 }
    }
}
print("stopover parity: fieldMismatches=\(fieldMismatches) dateMismatches=\(dateMismatches)")
precondition(fieldMismatches == 0 && dateMismatches == 0)

func median(_ a: [Double]) -> Double { let s = a.sorted(); return s[s.count/2] }
func stats(_ name: String, _ xs: [Double]) {
    let label = name.padding(toLength: 28, withPad: " ", startingAt: 0)
    print(label + String(format: " median %8.1f us   mean %8.1f us   min %8.1f us", median(xs), xs.reduce(0,+)/Double(xs.count), xs.min()!))
}

for _ in 0..<20 { _ = bloodCall(); _ = swiftCall() }
var swiftDecodeTimes: [Double] = []
var swiftMapTimes: [Double] = []
var bloodTimes: [Double] = []
var cOnly: [Double] = []
var respDecode: [Double] = []
var mapTimes: [Double] = []

for _ in 0..<iterations {
    var t0 = DispatchTime.now().uptimeNanoseconds
    let dto = try! JSONDecoder().decode(RadarResponseDTO.self, from: sampleData)
    let t1 = DispatchTime.now().uptimeNanoseconds
    swiftDecodeTimes.append(Double(t1 - t0) / 1000.0)
    let sv = dto.movements.compactMap { $0.vehicle(prefix: "bvg:") }.filter { viewport.contains($0.coordinate) }
    let t2 = DispatchTime.now().uptimeNanoseconds
    swiftMapTimes.append(Double(t2 - t1) / 1000.0)
    t0 = t2
    var w: UInt64 = 0
    reqBytes.withUnsafeBufferPointer { p in
        outBuf.withUnsafeMutableBufferPointer { o in
            errBuf.withUnsafeMutableBufferPointer { e in
                _ = rv_radar_decode(p.baseAddress, p.count, o.baseAddress, o.count, &w, e.baseAddress, e.count)
            }
        }
    }
    let t3 = DispatchTime.now().uptimeNanoseconds
    cOnly.append(Double(t3 - t0) / 1000.0)
    let text = String(decoding: outBuf[0..<Int(w)], as: UTF8.self)
    let bresp = try! JSONDecoder().decode(BR.self, from: Data(text.utf8))
    let t4 = DispatchTime.now().uptimeNanoseconds
    respDecode.append(Double(t4 - t3) / 1000.0)
    _ = mapVehicles(bresp)
    let t5 = DispatchTime.now().uptimeNanoseconds
    mapTimes.append(Double(t5 - t4) / 1000.0)
    bloodTimes.append(Double(t5 - t0) / 1000.0)
    _ = sv
}
print("iterations: \(iterations)   sample: \(sample.utf8.count) bytes   build: swiftc -O + blood --release")
stats("Swift JSONDecoder decode", swiftDecodeTimes)
stats("Swift map+filter", swiftMapTimes)
stats("Blood C decode", cOnly)
stats("Swift decode of Blood response", respDecode)
stats("Swift map Blood response", mapTimes)
stats("Swift full path", swiftDecodeTimes.enumerated().map { $0.element + swiftMapTimes[$0.offset] })
stats("Blood full path", bloodTimes)
let swiftFull = swiftDecodeTimes.enumerated().map { $0.element + swiftMapTimes[$0.offset] }
print(String(format: "speedup (full path): %.2fx", median(swiftFull) / median(bloodTimes)))