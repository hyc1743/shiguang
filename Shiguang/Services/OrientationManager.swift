import Combine
import SwiftUI
import UIKit

@MainActor
final class OrientationManager: ObservableObject {
    static let shared = OrientationManager()

    @Published private(set) var allowedOrientations: UIInterfaceOrientationMask = .portrait

    private init() {}

    func setLandscapeAllowed(_ allowed: Bool) {
        let target: UIInterfaceOrientationMask = allowed ? .allButUpsideDown : .portrait
        guard allowedOrientations != target else { return }
        allowedOrientations = target

        let windowScene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first

        guard let windowScene else { return }
        let rootVC = windowScene.windows.first(where: \.isKeyWindow)?.rootViewController
            ?? windowScene.windows.first?.rootViewController
        rootVC?.setNeedsUpdateOfSupportedInterfaceOrientations()

        if !allowed {
            let preferences = UIWindowScene.GeometryPreferences.iOS(interfaceOrientations: .portrait)
            windowScene.requestGeometryUpdate(preferences) { _ in }
        }
    }
}
