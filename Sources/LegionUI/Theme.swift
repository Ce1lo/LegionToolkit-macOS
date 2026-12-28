import SwiftUI

enum LegionTheme {
    // Legion Power Mode Accent Colors
    static let quiet = Color(red: 0.22, green: 0.56, blue: 0.98)       // Cool blue
    static let balanced = Color(red: 0.56, green: 0.62, blue: 0.72)    // Crisp neutral slate
    static let performance = Color(red: 0.94, green: 0.26, blue: 0.28) // Legion red
    static let custom = Color(red: 0.64, green: 0.36, blue: 0.96)      // LLT purple

    // Semantic colors
    static let batteryGood = Color(red: 0.20, green: 0.78, blue: 0.44)
    static let batteryWarn = Color(red: 0.96, green: 0.65, blue: 0.14)
    static let thermalHot = Color(red: 0.95, green: 0.30, blue: 0.25)
    static let thermalWarm = Color(red: 0.96, green: 0.62, blue: 0.18)
    static let thermalCool = Color(red: 0.25, green: 0.68, blue: 0.98)
    static let accentCyan = Color(red: 0.18, green: 0.75, blue: 0.92)

    static func tempColor(_ celsius: Double) -> Color {
        if celsius >= 85 { return thermalHot }
        if celsius >= 70 { return thermalWarm }
        return thermalCool
    }

    static func batteryColor(_ percent: Int) -> Color {
        if percent <= 20 { return thermalHot }
        if percent <= 40 { return batteryWarn }
        return batteryGood
    }
}

struct LegionCard<Content: View>: View {
    let padding: CGFloat
    @ViewBuilder let content: Content

    init(padding: CGFloat = 14, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.regularMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
            )
    }
}

struct StatPill: View {
    let icon: String
    let value: String
    let tint: Color

    init(icon: String, value: String, tint: Color = .secondary) {
        self.icon = icon
        self.value = value
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(tint.opacity(0.12))
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(tint.opacity(0.22), lineWidth: 0.75)
                )
        )
    }
}

struct QuickToggleTile: View {
    let title: String
    let subtitle: String?
    let icon: String
    let isOn: Bool
    let isAvailable: Bool
    let accent: Color
    let action: () -> Void

    init(
        title: String,
        subtitle: String? = nil,
        icon: String,
        isOn: Bool,
        isAvailable: Bool = true,
        accent: Color = .accentColor,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.isOn = isOn
        self.isAvailable = isAvailable
        self.accent = accent
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(isOn && isAvailable ? accent : Color.primary.opacity(0.09))
                        .frame(width: 26, height: 26)
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(isOn && isAvailable ? Color.white : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(isAvailable ? .primary : .secondary)
                        .lineLimit(1)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isOn && isAvailable ? accent.opacity(0.14) : Color.primary.opacity(0.045))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(
                                isOn && isAvailable ? accent.opacity(0.38) : Color.primary.opacity(0.07),
                                lineWidth: 1
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!isAvailable)
        .opacity(isAvailable ? 1.0 : 0.55)
    }
}

struct SectionHeader: View {
    let title: String
    let icon: String
    let subtitle: String?

    init(_ title: String, icon: String, subtitle: String? = nil) {
        self.title = title
        self.icon = icon
        self.subtitle = subtitle
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}

struct MetricCard: View {
    let title: String
    let value: String
    let detail: String
    let icon: String
    let tint: Color
    let progress: Double?

    init(
        title: String,
        value: String,
        detail: String,
        icon: String,
        tint: Color,
        progress: Double? = nil
    ) {
        self.title = title
        self.value = value
        self.detail = detail
        self.icon = icon
        self.tint = tint
        self.progress = progress
    }

    var body: some View {
        LegionCard(padding: 13) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label(title, systemImage: icon)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Circle()
                        .fill(tint.opacity(0.22))
                        .frame(width: 8, height: 8)
                }
                Text(value)
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if let progress {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(tint.gradient)
                                .frame(width: max(4, geo.size.width * min(max(progress, 0), 1)))
                        }
                    }
                    .frame(height: 5)
                }

                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

enum DashboardTab: String, CaseIterable, Identifiable {
    case overview
    case power
    case display
    case keyboard
    case automation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Tổng quan"
        case .power: return "Hiệu năng & Pin"
        case .display: return "Màn hình"
        case .keyboard: return "Bàn phím & Thiết bị"
        case .automation: return "Tự động & Cài đặt"
        }
    }

    var icon: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .power: return "bolt.batteryblock"
        case .display: return "display"
        case .keyboard: return "keyboard"
        case .automation: return "slider.horizontal.3"
        }
    }
}
