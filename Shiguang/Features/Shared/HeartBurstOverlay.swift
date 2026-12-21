import SwiftUI

struct HeartBurstOverlay: View {
    let triggerID: UUID?

    @State private var lastProcessedID: UUID? = nil
    @State private var burstSession: UUID? = nil
    @State private var isExpanded: Bool = false
    @State private var showGlow: Bool = false
    @State private var fadeOut: Bool = false
    @State private var animationTask: Task<Void, Never>? = nil

    private struct HeartParticle: Identifiable {
        let id: Int
        let angleDegrees: Double
        let distance: CGFloat
        let size: CGFloat
        let rotation: Double
        let delay: Double
        let lift: CGFloat
    }

    private let particles: [HeartParticle] = [
        HeartParticle(id: 0, angleDegrees: -145, distance: 76, size: 22, rotation: -22, delay: 0.00, lift: 22),
        HeartParticle(id: 1, angleDegrees: -115, distance: 92, size: 16, rotation: -12, delay: 0.03, lift: 32),
        HeartParticle(id: 2, angleDegrees: -82, distance: 84, size: 20, rotation: 8, delay: 0.02, lift: 38),
        HeartParticle(id: 3, angleDegrees: -48, distance: 94, size: 17, rotation: 18, delay: 0.04, lift: 28),
        HeartParticle(id: 4, angleDegrees: -18, distance: 78, size: 24, rotation: 26, delay: 0.01, lift: 18),
        HeartParticle(id: 5, angleDegrees: 22, distance: 72, size: 15, rotation: 14, delay: 0.05, lift: 10),
        HeartParticle(id: 6, angleDegrees: 158, distance: 70, size: 15, rotation: -18, delay: 0.04, lift: 12),
        HeartParticle(id: 7, angleDegrees: -100, distance: 56, size: 14, rotation: -6, delay: 0.06, lift: 44),
        HeartParticle(id: 8, angleDegrees: -62, distance: 58, size: 13, rotation: 11, delay: 0.05, lift: 42),
        HeartParticle(id: 9, angleDegrees: 125, distance: 60, size: 12, rotation: -24, delay: 0.07, lift: 6)
    ]

    init(triggerID: UUID?) {
        self.triggerID = triggerID
    }

    var body: some View {
        ZStack {
            if burstSession != nil {
                // Soft red radial glow
                RadialGradient(
                    colors: [
                        DesignTokens.favoriteRed.opacity(showGlow ? 0.42 : 0),
                        DesignTokens.favoriteRed.opacity(showGlow ? 0.14 : 0),
                        Color.clear
                    ],
                    center: .center,
                    startRadius: 8,
                    endRadius: isExpanded ? 150 : 60
                )
                .scaleEffect(isExpanded ? 1.15 : 0.45)
                .opacity(fadeOut ? 0 : 1)

                // Bursting secondary hearts
                ForEach(particles) { particle in
                    let radians = particle.angleDegrees * .pi / 180.0
                    let targetX = CGFloat(cos(radians)) * particle.distance
                    let targetY = CGFloat(sin(radians)) * particle.distance - particle.lift

                    Image(systemName: "heart.fill")
                        .font(.system(size: particle.size, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(hex: 0xFF6B7B), DesignTokens.favoriteRed],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: DesignTokens.favoriteRed.opacity(0.55), radius: 8, x: 0, y: 2)
                        .scaleEffect(isExpanded ? 1.0 : 0.15)
                        .rotationEffect(.degrees(isExpanded ? particle.rotation : 0))
                        .offset(
                            x: isExpanded ? targetX : 0,
                            y: isExpanded ? targetY : 0
                        )
                        .opacity(fadeOut ? 0 : (isExpanded ? 0.95 : 0))
                        .animation(
                            isExpanded
                                ? .spring(response: 0.46, dampingFraction: 0.62).delay(particle.delay)
                                : nil,
                            value: isExpanded
                        )
                }

                // Hero central heart
                Image(systemName: "heart.fill")
                    .font(.system(size: 74, weight: .bold))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color(hex: 0xFF7080), DesignTokens.favoriteRed],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .shadow(color: DesignTokens.favoriteRed.opacity(0.65), radius: 22, x: 0, y: 6)
                    .scaleEffect(isExpanded ? 1.08 : 0.2)
                    .offset(y: fadeOut ? -28 : 0)
                    .opacity(fadeOut ? 0 : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: triggerID) { newValue in
            guard let newValue = newValue, newValue != lastProcessedID else { return }
            lastProcessedID = newValue
            playBurst(sessionID: newValue)
        }
        .onDisappear {
            animationTask?.cancel()
            animationTask = nil
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                burstSession = nil
                isExpanded = false
                showGlow = false
                fadeOut = false
            }
        }
    }

    private func playBurst(sessionID: UUID) {
        animationTask?.cancel()

        // Reset animation state immediately without animating a retraction back to center.
        var resetTx = Transaction()
        resetTx.disablesAnimations = true
        withTransaction(resetTx) {
            burstSession = sessionID
            isExpanded = false
            showGlow = false
            fadeOut = false
        }

        animationTask = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled, burstSession == sessionID else { return }

            withAnimation(.spring(response: 0.34, dampingFraction: 0.56)) {
                isExpanded = true
                showGlow = true
            }

            try? await Task.sleep(nanoseconds: 340_000_000)
            guard !Task.isCancelled, burstSession == sessionID else { return }

            withAnimation(.easeOut(duration: 0.34)) {
                fadeOut = true
                showGlow = false
            }

            try? await Task.sleep(nanoseconds: 360_000_000)
            guard !Task.isCancelled, burstSession == sessionID else { return }

            burstSession = nil
            isExpanded = false
            fadeOut = false
        }
    }
}
