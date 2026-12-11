import SwiftUI
import UIKit

enum Palette {
    static let accent = Color(red: 0.49, green: 0.83, blue: 0.63)
    static let canvasTop = Color(red: 0.039, green: 0.047, blue: 0.043)
    static let canvasBottom = Color(red: 0.067, green: 0.086, blue: 0.075)
    static let ink = Color(white: 0.93)
    static let inkDim = Color(white: 0.58)
    static let hairline = Color.white.opacity(0.10)
}

struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Palette.canvasTop, Palette.canvasBottom],
                           startPoint: .top,
                           endPoint: .bottom)
            RadialGradient(colors: [Palette.accent.opacity(0.11), .clear],
                           center: .topTrailing,
                           startRadius: 8,
                           endRadius: 430)
            RadialGradient(colors: [Color(red: 0.28, green: 0.46, blue: 0.86).opacity(0.09), .clear],
                           center: .bottomLeading,
                           startRadius: 8,
                           endRadius: 380)
        }
        .ignoresSafeArea()
    }
}

extension View {
    /// iOS 26 走原生 Liquid Glass，旧系统退回到 ultraThinMaterial + 细描边
    @ViewBuilder
    func glassSurface<S: InsettableShape>(_ shape: S, tint: Color? = nil) -> some View {
        if #available(iOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint), in: shape)
            } else {
                self.glassEffect(.regular, in: shape)
            }
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Palette.hairline, lineWidth: 0.7))
        }
    }
}

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
