import Foundation
import SwiftUI
import HyperCore

enum Fmt {
    private static var cache: [String: NumberFormatter] = [:]

    private static func formatter(_ minD: Int, _ maxD: Int, group: Bool) -> NumberFormatter {
        let key = "\(minD)-\(maxD)-\(group)"
        if let f = cache[key] { return f }
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.numberStyle = .decimal
        f.usesGroupingSeparator = group
        // "45 037.5": a comma would read as the decimal separator that many keyboards type. Narrow and non-breaking.
        f.groupingSeparator = "\u{202f}"
        f.decimalSeparator = "."
        f.minimumFractionDigits = minD
        f.maximumFractionDigits = maxD
        f.roundingMode = .halfEven
        cache[key] = f
        return f
    }

    static func num(_ x: Double, _ d: Int, group: Bool = true) -> String {
        guard x.isFinite else { return "—" }
        return formatter(d, d, group: group).string(from: NSNumber(value: x)) ?? "—"
    }

    /// Price with automatic precision (Hyperliquid style: 5 significant figures).
    static func price(_ x: Double, decimals: Int? = nil) -> String {
        guard x.isFinite, x != 0 else { return x == 0 ? "0" : "—" }
        let d = decimals ?? autoDecimals(x)
        return num(x, d)
    }

    static func autoDecimals(_ x: Double) -> Int {
        let a = abs(x)
        guard a > 0 else { return 2 }
        let intDigits = Int(floor(log10(a))) + 1
        return max(0, min(8, 5 - intDigits))
    }

    static func size(_ x: Double, _ szDecimals: Int) -> String { num(x, szDecimals) }

    static func usd(_ x: Double, _ d: Int = 2) -> String {
        guard x.isFinite else { return "—" }
        return (x < 0 ? "-$" : "$") + num(abs(x), d)
    }

    static func signedUsd(_ x: Double, _ d: Int = 2) -> String {
        guard x.isFinite else { return "—" }
        return (x > 0 ? "+$" : x < 0 ? "-$" : "$") + num(abs(x), d)
    }

    static func pct(_ x: Double, _ d: Int = 2, signed: Bool = true) -> String {
        guard x.isFinite else { return "—" }
        let s = num(x * 100, d)
        return (signed && x > 0 ? "+" : "") + s + "%"
    }

    static func compact(_ x: Double) -> String {
        let a = abs(x)
        let sign = x < 0 ? "-" : ""
        switch a {
        case 1e9...: return sign + num(a / 1e9, 2) + "B"
        case 1e6...: return sign + num(a / 1e6, 2) + "M"
        case 1e3...: return sign + num(a / 1e3, 1) + "K"
        default: return sign + num(a, 2)
        }
    }

    static func compactUsd(_ x: Double) -> String { (x < 0 ? "-$" : "$") + compact(abs(x)) }

    /// Chart axis: "$0", "$500", "$1.5K", "-$2M" — no digits that say nothing.
    static func axisUsd(_ x: Double) -> String {
        let a = abs(x)
        let (div, unit): (Double, String) = a >= 1e9 ? (1e9, "B") : a >= 1e6 ? (1e6, "M") : a >= 1e3 ? (1e3, "K") : (1, "")
        let v = a / div
        let digits = (0...2).first { abs((v * pow(10, Double($0))).rounded() - v * pow(10, Double($0))) < 1e-6 } ?? 2
        return (x < 0 && v > 0 ? "-$" : "$") + num(v, digits) + unit
    }

    static let timeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static let dateTimeFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f
    }()

    static func time(_ d: Date) -> String { timeFmt.string(from: d) }
    static func dateTime(_ d: Date) -> String { dateTimeFmt.string(from: d) }

    static func countdown(_ seconds: Int) -> String {
        let s = max(0, seconds)
        return String(format: "%02d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
    }

    /// Parses user input. A single comma or dot is always the decimal separator: "65,345" and "65.345" are
    /// both 65.345 (the iOS keypad has only one of them, depending on the region); 65 thousand is "65000".
    /// Thousands are grouped only where it is unmistakable: "60 000", "1,234.5", "1.234,5", "1,234,567".
    static func parse(_ s: String) -> Double? {
        guard let t = normalized(s), let v = Double(t), v.isFinite else { return nil }
        return v
    }

    /// The input as plain digits with a dot; nil when empty or when the separators make no sense.
    private static func normalized(_ s: String) -> String? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        for sp in [" ", "\u{00a0}", "\u{202f}", "'", "’", "_"] { t = t.replacingOccurrences(of: sp, with: "") }
        guard !t.isEmpty else { return nil }
        let dots = t.filter { $0 == "." }.count, commas = t.filter { $0 == "," }.count
        if dots > 0 && commas > 0 {
            // The last separator is the decimal one, the other groups thousands.
            guard let ld = t.lastIndex(of: "."), let lc = t.lastIndex(of: ",") else { return nil }
            if lc > ld { t = t.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".") }
            else { t = t.replacingOccurrences(of: ",", with: "") }
        } else if commas > 1 || dots > 1 {
            // Several identical separators can only group thousands: "1,234,567" / "1.234.567".
            let sep: Character = commas > 1 ? "," : "."
            let groups = t.split(separator: sep, omittingEmptySubsequences: false)
            guard groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            t = groups.joined()
        } else if commas == 1 {
            t = t.replacingOccurrences(of: ",", with: ".")
        }
        return t
    }

    /// What a number field shows after an edit: a typed comma becomes a dot, as in every price of the app.
    /// A second separator is ignored: "65.2" + "," + "7" must not turn into 652.7.
    static func typed(_ new: String, old: String) -> String {
        let separators = new.filter { $0 == "." || $0 == "," }.count
        if old.contains("."), separators > 1, new.count == old.count + 1 { return old }
        guard new.contains(",") else { return new }
        return normalized(new) ?? new
    }

    static func isBlank(_ s: String) -> Bool { s.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Something is typed but it is not a number. Forms must refuse it, never treat it as an empty field.
    static func isInvalid(_ s: String) -> Bool { !isBlank(s) && parse(s) == nil }

    /// An optional positive field: nil when empty, −1 (refused by validation) when it isn't a number above zero.
    static func optionalInput(_ s: String) -> Double? {
        if isBlank(s) { return nil }
        guard let v = parse(s), v > 0 else { return -1 }
        return v
    }

    /// For MAX buttons: rounded down, so the amount never exceeds the balance.
    static func inputMax(_ x: Double, _ d: Int) -> String {
        guard x.isFinite, x > 0 else { return "0" }
        return HLNum.wire(HLNum.round(x, places: d, mode: .down))
    }

    static func input(_ x: Double, _ d: Int) -> String {
        guard x.isFinite else { return "" }
        var s = num(x, d, group: false)
        if s.contains(".") {
            while s.hasSuffix("0") { s.removeLast() }
            if s.hasSuffix(".") { s.removeLast() }
        }
        return s
    }
}

/// Visual themes. Classic is the original Hyperliquid-like look; Neon is a purple/cyan
/// glassy style (inspired by Straddle).
enum AppTheme: String, CaseIterable, Identifiable, Codable {
    case classic, neon, graphite, ocean, amber, black, light
    var id: String { rawValue }
    var title: String {
        switch self {
        case .classic: return L("Classic")
        case .neon: return L("Neon")
        case .graphite: return L("Graphite")
        case .ocean: return L("Ocean")
        case .amber: return L("Amber")
        case .black: return L("Black")
        case .light: return L("Light")
        }
    }
    var isDark: Bool { self != .light }

    /// Read by the colors below; set from AppModel.theme.
    static var current: AppTheme = AppTheme(rawValue: UserDefaults.standard.string(forKey: "theme") ?? "") ?? .classic {
        didSet { colors = current.palette }
    }
    fileprivate static var colors: ThemePalette = current.palette

    var palette: ThemePalette { ThemePalette.of(self) }
    var cardRadius: CGFloat { self == .neon ? 18 : 12 }
    /// Card outline strength; Classic has none.
    var outline: Double {
        switch self {
        case .classic: return 0
        case .light: return 0.16
        case .black: return 0.13
        default: return 0.07
        }
    }
}

/// Text and price colors keep a contrast of at least 4.5:1 on cards (muted text on the darker fields too),
/// except the original Classic and Neon colors.
struct ThemePalette {
    let bg, card, card2, green, red, accent, accent2, muted: Color
    var ink = Color.white
    var onAccent = Color.black
    var orange = Color.orange
    var yellow = Color.yellow

    static func of(_ t: AppTheme) -> ThemePalette {
        switch t {
        case .classic: return classic
        case .neon: return neon
        case .graphite: return graphite
        case .ocean: return ocean
        case .amber: return amber
        case .black: return black
        case .light: return light
        }
    }

    private static let classic = ThemePalette(
        bg: Color(hex: 0x0A1417), card: Color(hex: 0x142124), card2: Color(hex: 0x1C2B2E),
        green: Color(hex: 0x29D49E), red: Color(hex: 0xF04A5C), accent: Color(hex: 0x57EBCC), accent2: Color(hex: 0x57EBCC),
        muted: Color(hex: 0x8C8C8C))
    private static let neon = ThemePalette(
        bg: Color(hex: 0x06060B), card: Color(hex: 0x13121C), card2: Color(hex: 0x1C1A26),
        green: Color(hex: 0x33E6AD), red: Color(hex: 0xFF597A), accent: Color(hex: 0x9E4DFF), accent2: Color(hex: 0x24DEF5),
        muted: Color.white.opacity(0.62))
    private static let graphite = ThemePalette(
        bg: Color(hex: 0x16181D), card: Color(hex: 0x1F2228), card2: Color(hex: 0x2C3038),
        green: Color(hex: 0x2EBDA5), red: Color(hex: 0xF7605D), accent: Color(hex: 0xB3A1FF), accent2: Color(hex: 0xB3A1FF),
        muted: Color(hex: 0x9DA3AE))
    private static let ocean = ThemePalette(
        bg: Color(hex: 0x071426), card: Color(hex: 0x0E2038), card2: Color(hex: 0x17304F),
        green: Color(hex: 0x2FD6A0), red: Color(hex: 0xFF6470), accent: Color(hex: 0x38C6F4), accent2: Color(hex: 0x38C6F4),
        muted: Color(hex: 0x8FA6C0))
    private static let amber = ThemePalette(
        bg: Color(hex: 0x0B0E11), card: Color(hex: 0x181C22), card2: Color(hex: 0x252B33),
        green: Color(hex: 0x10CE84), red: Color(hex: 0xF8566B), accent: Color(hex: 0xF3BC1B), accent2: Color(hex: 0xF3BC1B),
        muted: Color(hex: 0x929AA5))
    private static let black = ThemePalette(
        bg: Color(hex: 0x000000), card: Color(hex: 0x0E0E10), card2: Color(hex: 0x1E1E21),
        green: Color(hex: 0x2EDB8A), red: Color(hex: 0xFF5063), accent: Color(hex: 0x4C9DFF), accent2: Color(hex: 0x4C9DFF),
        muted: Color(hex: 0x9A9AA0))
    private static let light = ThemePalette(
        bg: Color(hex: 0xE4E9EE), card: Color(hex: 0xFFFFFF), card2: Color(hex: 0xDCE3E9),
        green: Color(hex: 0x007A54), red: Color(hex: 0xC4122D), accent: Color(hex: 0x00697A), accent2: Color(hex: 0x00697A),
        muted: Color(hex: 0x474F57),
        ink: Color(hex: 0x0A0D10), onAccent: .white, orange: Color(hex: 0xA34A00), yellow: Color(hex: 0x8A6100))
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    static var hlGreen: Color { AppTheme.colors.green }
    static var hlRed: Color { AppTheme.colors.red }
    static var hlAccent: Color { AppTheme.colors.accent }
    /// Secondary accent (cyan in Neon).
    static var hlAccent2: Color { AppTheme.colors.accent2 }
    static var hlBg: Color { AppTheme.colors.bg }
    static var hlCard: Color { AppTheme.colors.card }
    static var hlCard2: Color { AppTheme.colors.card2 }
    static var hlMuted: Color { AppTheme.colors.muted }
    /// Main ink: lines, crosshair and outlines (white on dark themes, near-black on light).
    static var hlInk: Color { AppTheme.colors.ink }
    /// Text on accent / green / red fills.
    static var hlOnAccent: Color { AppTheme.colors.onAccent }
    /// Warnings and liquidation prices; the system orange and yellow are unreadable on white.
    static var hlOrange: Color { AppTheme.colors.orange }
    static var hlYellow: Color { AppTheme.colors.yellow }

    static func pnl(_ x: Double) -> Color { x > 0 ? .hlGreen : x < 0 ? .hlRed : .primary }
}

extension LinearGradient {
    /// Accent gradient (purple → cyan in Neon, flat accent in Classic).
    static var hlAccent: LinearGradient {
        LinearGradient(colors: [.hlAccent, .hlAccent2], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Screen background: flat in Classic; dark with soft purple/teal glows in Neon.
struct ThemedBackground: View {
    var body: some View {
        ZStack {
            Color.hlBg
            if AppTheme.current == .neon {
                GeometryReader { g in
                    Circle()
                        .fill(Color.hlAccent.opacity(0.22))
                        .frame(width: g.size.width * 0.9)
                        .blur(radius: 90)
                        .offset(x: g.size.width * 0.35, y: -g.size.width * 0.35)
                    Circle()
                        .fill(Color.hlAccent2.opacity(0.10))
                        .frame(width: g.size.width * 0.8)
                        .blur(radius: 100)
                        .offset(x: -g.size.width * 0.3, y: g.size.height * 0.75)
                }
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    func themedBackground() -> some View { background(ThemedBackground()) }
}
