#if os(watchOS)
import AegisDesign
import SwiftUI

/// The whole watch interface: the avatar, one line of status, and the
/// conversation's last exchange. The avatar is the control.
public struct WatchRootView: View {
    @StateObject private var model = WatchModel()

    public init() {}

    public var body: some View {
        ZStack {
            Palette.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    CoreView(phase: model.phase, level: model.level)
                        .frame(height: 118)
                        .contentShape(Circle())
                        .onTapGesture { model.tap() }
                        .accessibilityElement()
                        .accessibilityLabel(model.assistantName)
                        .accessibilityValue(model.statusLine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { model.tap() }

                    Text(model.statusLine.uppercased())
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .tracking(1.2)
                        .foregroundStyle(statusColor)
                        .multilineTextAlignment(.center)

                    if let fault = model.fault {
                        Text(fault)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.crit)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.heard.isEmpty {
                        Text(model.heard)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.dim)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.reply.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Rectangle().fill(Palette.accent.opacity(0.7)).frame(width: 2)
                            Text(model.reply)
                                .font(.system(size: 15))
                                .foregroundStyle(Palette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
    }

    private var statusColor: Color {
        switch model.phase {
        case .offline: return Palette.faint
        case .idle: return Palette.dim
        case .listening: return Palette.ok
        case .thinking: return Palette.info
        case .speaking: return Palette.warn
        }
    }
}
#endif
