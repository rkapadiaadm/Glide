import Foundation
import GlideCore
#if os(macOS)
import AVFoundation
import Speech
#endif

/// All 9 visual and lifecycle states for Compact Voice Mode (Section 19B).
public enum VoiceAssistantState: String, Codable, CaseIterable, Sendable {
    case idle
    case listening
    case understanding
    case planning
    case executing
    case waitingForConfirmation = "waiting_for_confirmation"
    case speaking
    case completed
    case error
}

public enum ResponseVerbosity: String, Codable, CaseIterable, Sendable {
    case terse
    case balanced
    case detailed
}

public struct VoiceConfiguration: Codable, Sendable, Equatable {
    public var pushToTalkEnabled: Bool
    public var wakeWordEnabled: Bool
    public var wakeWordPhrase: String
    public var continuousConversationMode: Bool
    public var speechRate: Float // 0.1 ... 1.0
    public var verbosity: ResponseVerbosity
    public var localeIdentifier: String
    public var keyboardOnlyMode: Bool
    public var isMuted: Bool
    public var retainRawRecordings: Bool // Must default to false (Section 9)

    public init(
        pushToTalkEnabled: Bool = true,
        wakeWordEnabled: Bool = false,
        wakeWordPhrase: String = "Hey Glide",
        continuousConversationMode: Bool = false,
        speechRate: Float = 0.52,
        verbosity: ResponseVerbosity = .balanced,
        localeIdentifier: String = "en-US",
        keyboardOnlyMode: Bool = false,
        isMuted: Bool = false,
        retainRawRecordings: Bool = false
    ) {
        self.pushToTalkEnabled = pushToTalkEnabled
        self.wakeWordEnabled = wakeWordEnabled
        self.wakeWordPhrase = wakeWordPhrase
        self.continuousConversationMode = continuousConversationMode
        self.speechRate = speechRate
        self.verbosity = verbosity
        self.localeIdentifier = localeIdentifier
        self.keyboardOnlyMode = keyboardOnlyMode
        self.isMuted = isMuted
        self.retainRawRecordings = retainRawRecordings
    }
}

public struct VADFrameDecision: Sendable, Equatable {
    public let isSpeech: Bool
    public let rmsEnergy: Float
    public let zeroCrossingRate: Float
    public let processingMs: Double
}

/// Fast local Voice Activity Detector using RMS energy + Zero-Crossing Rate with noise-floor adaptation.
/// Targets <50ms (typically <0.2ms per 20ms PCM frame).
public actor VoiceActivityDetector {
    private var noiseFloorRMS: Float
    private let energyMultiplier: Float
    private let minSpeechRMS: Float
    private var hangoverFramesRemaining: Int = 0
    private let hangoverFrameCount: Int

    public init(initialNoiseFloor: Float = 0.008, energyMultiplier: Float = 2.8, minSpeechRMS: Float = 0.015, hangoverFrameCount: Int = 8) {
        self.noiseFloorRMS = initialNoiseFloor
        self.energyMultiplier = energyMultiplier
        self.minSpeechRMS = minSpeechRMS
        self.hangoverFrameCount = hangoverFrameCount
    }

    public func processFrame(_ samples: [Float]) -> VADFrameDecision {
        let start = GlideClock.monotonicMs()
        guard !samples.isEmpty else {
            return VADFrameDecision(isSpeech: false, rmsEnergy: 0, zeroCrossingRate: 0, processingMs: GlideClock.monotonicMs() - start)
        }

        var sumSq: Float = 0
        var crossings = 0
        var prev = samples[0]
        for s in samples {
            sumSq += s * s
            if (s >= 0 && prev < 0) || (s < 0 && prev >= 0) {
                crossings += 1
            }
            prev = s
        }
        let rms = sqrt(sumSq / Float(samples.count))
        let zcr = Float(crossings) / Float(samples.count)

        let threshold = max(minSpeechRMS, noiseFloorRMS * energyMultiplier)
        let activeVoiceBand = zcr < 0.45 // Pure high-frequency hiss has very high ZCR
        let rawSpeech = (rms >= threshold) && activeVoiceBand

        let isSpeech: Bool
        if rawSpeech {
            hangoverFramesRemaining = hangoverFrameCount
            isSpeech = true
        } else if hangoverFramesRemaining > 0 {
            hangoverFramesRemaining -= 1
            isSpeech = true
        } else {
            // Slowly adapt background noise floor during silence
            noiseFloorRMS = noiseFloorRMS * 0.95 + rms * 0.05
            isSpeech = false
        }

        return VADFrameDecision(
            isSpeech: isSpeech,
            rmsEnergy: rms,
            zeroCrossingRate: zcr,
            processingMs: GlideClock.monotonicMs() - start
        )
    }
}

public struct StreamingUpdate: Sendable, Equatable {
    public let transcript: String
    public let isFinal: Bool
    public let wakeWordTriggered: Bool
    public let isInterruption: Bool
    public let speculativePreparationHints: [String]
    public let revisedObjective: String?
}

/// Manages streaming transcription, local wake-word detection ("Hey Glide"), safe speculative preparation,
/// and natural mid-flight interruptions (e.g., "Actually, make it Vancouver").
public actor StreamingTranscriptCoordinator {
    private var config: VoiceConfiguration
    private var activeObjective: String?
    private var partialTranscript: String = ""
    private var state: VoiceAssistantState = .idle
    private let interruptionMarkers = ["actually", "wait no", "make it", "instead", "change that to", "cancel that", "stop"]

    public init(config: VoiceConfiguration = VoiceConfiguration()) {
        self.config = config
    }

    public func currentState() -> VoiceAssistantState { state }
    public func currentObjective() -> String? { activeObjective }

    public func setState(_ newState: VoiceAssistantState) {
        self.state = newState
    }

    public func setActiveObjective(_ objective: String?) {
        self.activeObjective = objective
    }

    public func updateConfiguration(_ newConfig: VoiceConfiguration) {
        self.config = newConfig
    }

    public func ingestTranscript(_ text: String, isFinal: Bool) -> StreamingUpdate {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let wakePhrase = config.wakeWordPhrase.lowercased()
        let wakeHit = config.wakeWordEnabled && lower.hasPrefix(wakePhrase)

        let stripped: String
        if wakeHit {
            stripped = String(trimmed.dropFirst(config.wakeWordPhrase.count))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        } else {
            stripped = trimmed
        }

        partialTranscript = stripped

        // Detect natural interruption while already executing/planning/speaking
        let isBusy = (state == .executing || state == .planning || state == .speaking)
        let hasMarker = interruptionMarkers.contains { lower.contains($0) }
        var revisedObjective: String? = nil

        if isBusy && hasMarker && !stripped.isEmpty {
            if let current = activeObjective {
                revisedObjective = mergeCorrection(original: current, correction: stripped)
                activeObjective = revisedObjective
            } else {
                revisedObjective = stripped
                activeObjective = stripped
            }
            return StreamingUpdate(
                transcript: stripped,
                isFinal: isFinal,
                wakeWordTriggered: wakeHit,
                isInterruption: true,
                speculativePreparationHints: computeSafePrepHints(stripped),
                revisedObjective: revisedObjective
            )
        }

        if isFinal && !stripped.isEmpty {
            activeObjective = stripped
        }

        // Safe, reversible speculative preparation hints during partial speech (Section 8B)
        let hints = computeSafePrepHints(stripped)
        return StreamingUpdate(
            transcript: stripped,
            isFinal: isFinal,
            wakeWordTriggered: wakeHit,
            isInterruption: false,
            speculativePreparationHints: hints,
            revisedObjective: nil
        )
    }

    private func computeSafePrepHints(_ text: String) -> [String] {
        let lower = text.lowercased()
        var hints: [String] = []
        if lower.contains("safari") { hints.append("prewarm_connector:Safari") }
        if lower.contains("chrome") { hints.append("prewarm_connector:Google Chrome") }
        if lower.contains("finder") || lower.contains("downloads") || lower.contains("folder") {
            hints.append("prewarm_connector:Finder")
        }
        if lower.contains("calendar") || lower.contains("meeting") { hints.append("prewarm_connector:Calendar") }
        if lower.contains("reminder") { hints.append("prewarm_connector:Reminders") }
        if lower.contains("spreadsheet") || lower.contains("excel") || lower.contains("csv") {
            hints.append("prewarm_connector:Spreadsheet")
        }
        if lower.contains("fusion") { hints.append("prewarm_connector:Autodesk Fusion") }
        return hints
    }

    private func mergeCorrection(original: String, correction: String) -> String {
        let lower = correction.lowercased()
        // Example: "Open Safari and search for flights to Toronto" + "Actually, make it Vancouver"
        if let range = lower.range(of: "make it ") {
            let replacement = String(correction[range.upperBound...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            if let toRange = original.range(of: " to ", options: [.caseInsensitive, .backwards]) {
                return String(original[..<toRange.upperBound]) + replacement
            }
            return "\(original) [updated: \(replacement)]"
        }
        if let range = lower.range(of: "change that to ") {
            let replacement = String(correction[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            return replacement
        }
        return correction
    }
}

#if os(macOS)
/// Native macOS audio capture, on-device Speech recognition, and interruptible AVSpeechSynthesizer TTS.
@MainActor
public final class MacOSVoiceIO: NSObject {
    private let synthesizer = AVSpeechSynthesizer()
    private var audioEngine: AVAudioEngine?
    private var recognitionTask: SFSpeechRecognitionTask?
    private var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    private let vad = VoiceActivityDetector()

    public override init() {
        super.init()
    }

    public func speak(_ text: String, rate: Float = 0.52, locale: String = "en-US") {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = min(max(rate, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
        utterance.voice = AVSpeechSynthesisVoice(language: locale)
        synthesizer.speak(utterance)
    }

    public func stopSpeakingImmediately() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    public func startListening(
        locale: String = "en-US",
        onPartial: @escaping @Sendable (String, Bool, Float) -> Void
    ) throws {
        stopListening()
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.isAvailable else {
            throw GlideError.unsupportedOnPlatform("Apple Speech recognizer is not available for locale \(locale).")
        }
        let engine = AVAudioEngine()
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        let inputNode = engine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [vad] buffer, _ in
            request.append(buffer)
            if let channelData = buffer.floatChannelData?[0] {
                let count = Int(buffer.frameLength)
                let slice = Array(UnsafeBufferPointer(start: channelData, count: count))
                Task {
                    let decision = await vad.processFrame(slice)
                    if decision.isSpeech {
                        onPartial("", false, decision.rmsEnergy)
                    }
                }
            }
        }

        engine.prepare()
        try engine.start()
        self.audioEngine = engine
        self.recognitionRequest = request
        self.recognitionTask = recognizer.recognitionTask(with: request) { result, _ in
            if let result {
                onPartial(result.bestTranscription.formattedString, result.isFinal, 0.5)
            }
        }
    }

    public func stopListening() {
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        recognitionRequest?.endAudio()
        recognitionTask?.cancel()
        audioEngine = nil
        recognitionRequest = nil
        recognitionTask = nil
    }
}
#endif
