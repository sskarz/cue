import AVFoundation
import Foundation

/// Tactile paper and wood cues for wake, action, confirm, and abort feedback.
@MainActor
public final class SoundCuePlayer {
    public static let shared = SoundCuePlayer()

    public enum Cue: CaseIterable, Sendable {
        case wake
        case listening
        case done
        case confirm
        case abort
        case noted
        case sleep
        case tick
        case action
        /// Something failed and Benson stopped (bad key, provider error, mic unavailable).
        case error
        /// The open-mic window closed on its own; the wake word is needed again.
        case sessionClosed
    }

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24_000, channels: 1)!
    private var buffers: [Cue: AVAudioPCMBuffer] = [:]
    private var lastActionUptime: Double = 0
    private var isSetup = false
    private var idleStopTask: Task<Void, Never>?

    private init() {}

    /// Until when (uptime) the last chime plays, so the microphone's voice detection does not take it for the user.
    public private(set) var playingUntilUptime: Double = 0

    public func play(_ cue: Cue) {
        guard AppState.shared.enableChimes else { return }
        setupIfNeeded()
        guard let buf = buffers[cue] else { return }
        playingUntilUptime = ProcessInfo.processInfo.systemUptime + Double(buf.frameLength) / format.sampleRate
        idleStopTask?.cancel()
        if !engine.isRunning {
            try? engine.start()
        }
        player.stop()
        player.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        player.play()

        // Auto-stop CoreAudio engine 1.5s after chime finishes so CoreAudio HAL stays idle (0% idle CPU/battery).
        let chimeDurationSec = Double(buf.frameLength) / format.sampleRate
        let stopDelayNs = UInt64((chimeDurationSec + 1.5) * 1_000_000_000)
        idleStopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: stopDelayNs)
            guard !Task.isCancelled, let self else { return }
            self.player.stop()
            if self.engine.isRunning {
                self.engine.stop()
            }
            self.idleStopTask = nil
        }
    }

    /// Keep rapid steps quiet and never interrupt a cue already playing.
    public func playActionIfAppropriate() {
        let now = ProcessInfo.processInfo.systemUptime
        guard AppState.shared.enableChimes, now >= playingUntilUptime,
              now - lastActionUptime >= 1.0 else { return }
        lastActionUptime = now
        play(.action)
    }

    private func setupIfNeeded() {
        guard !isSetup else { return }
        isSetup = true
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.24

        let names: [Cue: String] = [
            .wake: "wake", .done: "done", .confirm: "confirm", .abort: "abort",
            .noted: "noted", .sleep: "abort", .tick: "tick", .error: "error",
            .sessionClosed: "noted", .action: "action", .listening: "listening"
        ]
        for (cue, name) in names {
            guard let url = Bundle.module.url(forResource: name, withExtension: "wav"),
                  let file = try? AVAudioFile(forReading: url),
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                frameCapacity: AVAudioFrameCount(file.length)),
                  (try? file.read(into: buffer)) != nil else { continue }
            buffers[cue] = buffer
        }
    }
}
