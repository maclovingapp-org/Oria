import AppKit

/// Subtle start/stop cues using built-in system sounds.
@MainActor
final class SoundPlayer {
    private lazy var start: NSSound? = Self.load("Tink")
    private lazy var stop: NSSound? = Self.load("Pop")

    func playStart() { play(start) }
    func playStop() { play(stop) }

    private func play(_ sound: NSSound?) {
        guard let sound else { return }
        sound.stop()
        sound.play()
    }

    private static func load(_ name: String) -> NSSound? {
        let sound = NSSound(contentsOfFile: "/System/Library/Sounds/\(name).aiff", byReference: true)
        sound?.volume = 0.35
        return sound
    }
}
