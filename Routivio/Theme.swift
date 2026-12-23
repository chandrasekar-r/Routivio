import SwiftUI
import MapKit

extension CLLocationCoordinate2D {
    static let linkedBerlinView = Self(latitude: 52.452355, longitude: 13.322135)
}

extension Color {
    static let night = Color(red: 0.047, green: 0.075, blue: 0.116)
    static let deck = Color(red: 0.099, green: 0.137, blue: 0.19)
    static let lime = Color(red: 0.8, green: 1, blue: 0.34)
}

extension TransitLine {
    var paint: UIColor {
        var hex = (colorHex ?? "").replacingOccurrences(of: "#", with: "")
        if hex.count == 3 { hex = hex.map { String(repeating: String($0), count: 2) }.joined() }
        if hex.count == 6, let n = Int(hex, radix: 16) {
            return UIColor(red: CGFloat(n >> 16)/255, green: CGFloat(n >> 8 & 255)/255,
                           blue: CGFloat(n & 255)/255, alpha: 1)
        }
        switch product {
        case .bus: return .systemPurple
        case .suburban: return .systemGreen
        case .tram: return .systemRed
        case .ferry: return .systemCyan
        default: return .systemBlue
        }
    }
}

struct Ticket: View {
    let line: TransitLine
    var body: some View {
        Text(line.displayName).font(.subheadline.bold().monospacedDigit())
            .foregroundStyle(.white).padding(.horizontal, 9).frame(minWidth: 48, minHeight: 30)
            .background(Color(line.paint).overlay(.black.opacity(0.28)).clipShape(.rect(cornerRadius: 8)))
    }
}

struct Keycap: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed && !reduced ? 0.96 : 1)
            .animation(reduced ? nil : .snappy(duration: 0.2), value: configuration.isPressed)
    }
}

extension View {
    func panel(_ radius: CGFloat = 24) -> some View {
        background(Color.night.opacity(0.96), in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.white.opacity(0.13)).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
    }
    func primaryAction() -> some View {
        font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Color.night)
            .background(Color.lime, in: .rect(cornerRadius: 16))
    }
}

struct Timing: View {
    let seconds: Int?
    var body: some View {
        if let seconds {
            Text(seconds > 45 ? "+\(max(1, seconds / 60)) min" : "On time")
                .font(.caption.bold()).foregroundStyle(seconds > 45 ? Color.orange : .lime)
        }
    }
}

struct RoutivioMark: View {
    let size: CGFloat

    var body: some View {
        Image("RoutivioMark")
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.235, style: .continuous))
            .accessibilityHidden(true)
    }
}
