import AVFoundation

enum AudioSessionService {
    static func configureAmbient() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .ambient || !session.categoryOptions.contains(.mixWithOthers) else {
            return
        }
        do {
            try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try session.setActive(true, options: [])
        } catch {
            // Keep silent failure: audio session setup can be unavailable in certain environments.
        }
    }
}
