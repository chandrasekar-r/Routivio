import SwiftUI
import MapKit

extension CLLocationCoordinate2D {
    static let linkedBerlinView = Self(latitude: 52.452355, longitude: 13.322135)
}

extension Color {
    static let night = Color(red: 0.047, green: 0.075, blue: 0.116)
    static let deck = Color(red: 0.099, green: 0.137, blue: 0.19)
    static let deckRaised = Color(red: 0.125, green: 0.18, blue: 0.235)
    static let edge = Color(red: 0.204, green: 0.267, blue: 0.325)
    static let muted = Color(red: 0.647, green: 0.714, blue: 0.773)
    static let selectedDeck = Color(red: 0.141, green: 0.20, blue: 0.169)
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
    /// Frosted dark glass for map chrome. Liquid Glass on iOS 26, a material
    /// with a night tint on iOS 17-18, and the opaque panel with Reduce Transparency.
    func panel(_ radius: CGFloat = 24) -> some View {
        modifier(FrostedPanel(radius: radius))
    }
    func surfaceCard(selected: Bool = false, radius: CGFloat = 18) -> some View {
        background(selected ? Color.selectedDeck : Color.deck, in: .rect(cornerRadius: radius))
            .overlay {
                RoundedRectangle(cornerRadius: radius).strokeBorder(selected ? Color.lime : Color.edge,
                                                                      lineWidth: selected ? 1.5 : 1)
                    .allowsHitTesting(false)
            }
    }
    func secondaryAction() -> some View {
        font(.subheadline.bold()).frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(Color.lime).surfaceCard(radius: 14)
    }
    func primaryAction() -> some View {
        font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Color.night)
            .background(Color.lime, in: .rect(cornerRadius: 16))
    }
}

struct FrostedPanel: ViewModifier {
    let radius: CGFloat
    @Environment(\.accessibilityReduceTransparency) private var solid

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return glass(content, shape)
            .overlay { shape.strokeBorder(.white.opacity(solid ? 0.13 : 0.16)).allowsHitTesting(false) }
    }

    @ViewBuilder
    private func glass(_ content: Content, _ shape: RoundedRectangle) -> some View {
        if solid {
            content.background {
                shape.fill(Color.night.opacity(0.96)).shadow(color: .black.opacity(0.22), radius: 12, y: 5)
            }
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26, *) {
                content.glassEffect(.regular.tint(Color.night.opacity(0.45)), in: shape)
            } else {
                frosted(content, shape)
            }
            #else
            frosted(content, shape)
            #endif
        }
    }

    private func frosted(_ content: Content, _ shape: RoundedRectangle) -> some View {
        content.background {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(Color.night.opacity(0.55))
            }
            .compositingGroup()
            .shadow(color: .black.opacity(0.22), radius: 12, y: 5)
        }
    }
}

/// Sheet background: the map stays visible, blurred, behind the night tint.
struct SheetGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var solid
    var body: some View {
        if solid {
            Color.night
        } else {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Color.night.opacity(0.68)
            }
        }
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
