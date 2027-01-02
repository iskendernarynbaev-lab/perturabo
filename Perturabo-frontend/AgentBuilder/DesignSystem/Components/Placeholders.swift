import SwiftUI

struct EmptyState: View {
    let icon: String
    let title: LocalizedStringKey
    var message: LocalizedStringKey?
    var actionTitle: LocalizedStringKey?
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 32)).secondaryText().accessibilityHidden(true)
            Text(title).font(.cardTitle)
            if let message { Text(message).font(.bodyText).secondaryText() }
            if let actionTitle { Button(actionTitle, action: action).buttonStyle(.secondary).padding(.top, 4) }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}

/// Кнопка для части приложения, которой может ещё не быть: тогда на её месте «Скоро».
struct IfReady<Content: View>: View {
    let feature: Feature
    @ViewBuilder var content: Content
    @Environment(AppModel.self) private var model

    init(_ feature: Feature, @ViewBuilder content: () -> Content) {
        self.feature = feature
        self.content = content()
    }

    var body: some View {
        if model.isSoon(feature) {
            Text("Скоро").font(.caption11).secondaryText().frame(height: 28).help("Эта возможность появится позже.")
        } else {
            content
        }
    }
}

/// Ошибка с понятным текстом и действием, если оно есть.
struct ErrorMessage: View {
    let error: BackendError
    let retry: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: Status.failed.icon)
            Text(error.message)
            Spacer(minLength: 12)
            switch error.action {
            case .retry: Button("Повторить", action: retry).buttonStyle(.secondaryCompact)
            case let .reconnect(service): Button("Подключить заново") { model.connect(service) }.buttonStyle(.secondaryCompact)
            case nil: EmptyView()
            }
        }
        .font(.bodyText)
        .card(padding: 12)
    }
}

/// Заглушка, пока список загружается.
struct LoadingCards: View {
    var count = 4
    var height: CGFloat = 132
    var minWidth: CGFloat = 260
    @State private var bright = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: minWidth), spacing: Metrics.cardGap)], spacing: Metrics.cardGap) {
            ForEach(0..<count, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Metrics.cardRadius).fill(Color.card).frame(height: height)
            }
        }
        .opacity(bright ? 1 : 0.5)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.8).repeatForever()) { bright = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Загружается")
    }
}
