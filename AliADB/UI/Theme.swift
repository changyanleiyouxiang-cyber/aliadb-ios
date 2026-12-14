import SwiftUI

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)
        let r, g, b, a: Double
        if cleaned.count == 8 {
            r = Double((value >> 24) & 0xFF) / 255.0
            g = Double((value >> 16) & 0xFF) / 255.0
            b = Double((value >> 8) & 0xFF) / 255.0
            a = Double(value & 0xFF) / 255.0
        } else {
            r = Double((value >> 16) & 0xFF) / 255.0
            g = Double((value >> 8) & 0xFF) / 255.0
            b = Double(value & 0xFF) / 255.0
            a = 1.0
        }
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

struct AliTheme {
    var id: String
    var name: String
    var accent: String
    var ink: String
    var isDark: Bool

    static let all: [AliTheme] = [
        AliTheme(id: "aurora", name: "极光蓝", accent: "#3B82F6", ink: "#0F172A", isDark: false),
        AliTheme(id: "mint", name: "薄荷绿", accent: "#10B981", ink: "#062E24", isDark: false),
        AliTheme(id: "sunset", name: "暮色橙", accent: "#F97316", ink: "#301A06", isDark: false),
        AliTheme(id: "midnight", name: "暗夜黑", accent: "#8B5CF6", ink: "#E5E7EB", isDark: true)
    ]

    static func byId(_ id: String) -> AliTheme {
        all.first { $0.id == id } ?? all[0]
    }

    var accentColor: Color { Color(hex: accent) }
    var inkColor: Color { Color(hex: ink) }
}

struct AliPage<Content: View>: View {
    @EnvironmentObject var store: AppStore
    let title: String
    let content: () -> Content

    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(title)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(store.theme.isDark ? Color.white : Color(hex: store.theme.ink))
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background((store.theme.isDark ? Color(hex: "#0B0F19") : Color(hex: "#F5F7FB")).ignoresSafeArea())
    }
}

struct AliCard<Content: View>: View {
    @EnvironmentObject var store: AppStore
    let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(store.theme.isDark ? Color(hex: "#161B29") : .white)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(store.theme.isDark ? Color.white.opacity(0.06) : Color.black.opacity(0.05), lineWidth: 1)
        )
    }
}

struct AliSectionTitle: View {
    @EnvironmentObject var store: AppStore
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(store.theme.accentColor)
    }
}

struct AliRow: View {
    @EnvironmentObject var store: AppStore
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top) {
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(store.theme.isDark ? Color.white.opacity(0.55) : Color(hex: "#6B7280"))
                .frame(width: 92, alignment: .leading)
            Text(detail)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(store.theme.isDark ? Color.white : Color(hex: "#111827"))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct AliActionButton: View {
    @EnvironmentObject var store: AppStore
    let title: String
    var destructive: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(destructive ? Color(hex: "#EF4444").opacity(0.14) : store.theme.accentColor.opacity(0.14))
                )
                .foregroundColor(destructive ? Color(hex: "#EF4444") : store.theme.accentColor)
        }
        .buttonStyle(.plain)
    }
}

struct AliOutput: View {
    @EnvironmentObject var store: AppStore
    let text: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(text.isEmpty ? "—" : text)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(store.theme.isDark ? Color.white.opacity(0.8) : Color(hex: "#1F2937"))
                .padding(10)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(store.theme.isDark ? Color.black.opacity(0.35) : Color(hex: "#F1F5F9"))
        )
    }
}
