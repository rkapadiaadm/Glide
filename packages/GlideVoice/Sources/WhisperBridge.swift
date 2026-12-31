import Foundation
import GlideCore

public struct WhisperTranscriptionResult: Codable, Sendable, Equatable {
    public let text: String
    public let language: String
    public let latencyMs: Double
    public let rawAudioRetained: Bool
}

/// Local whisper.cpp CLI bridge supporting multilingual transcription with zero raw-audio retention by default (Section 9).
public struct WhisperCPPTranscriber: Sendable {
    public let executablePath: String
    public let modelPath: String
    public let retainRawAudio: Bool

    public init(
        executablePath: String = "/opt/homebrew/bin/whisper-cli",
        modelPath: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".glide/models/ggml-base.en-q5_0.bin").path,
        retainRawAudio: Bool = false
    ) {
        self.executablePath = executablePath
        self.modelPath = modelPath
        self.retainRawAudio = retainRawAudio
    }

    public func isAvailable() -> Bool {
        FileManager.default.isExecutableFile(atPath: executablePath) &&
        FileManager.default.fileExists(atPath: modelPath)
    }

    /// Writes PCM16 mono 16kHz samples to an ephemeral WAV file, invokes local `whisper-cli`,
    /// and immediately deletes the temporary audio file unless `retainRawAudio` was explicitly opted into.
    public func transcribePCM16(samples: [Int16], language: String = "auto") throws -> WhisperTranscriptionResult {
        let start = GlideClock.monotonicMs()
        guard isAvailable() else {
            throw GlideError.modelUnavailable("Local whisper.cpp binary or model weights not found (\(executablePath), \(modelPath)).")
        }
        let tempWav = NSTemporaryDirectory() + "/glide_stt_\(UUID().uuidString).wav"
        let wavData = Self.encodeWAV16kMono(samples: samples)
        try wavData.write(to: URL(fileURLWithPath: tempWav), options: .atomic)
        defer {
            if !retainRawAudio {
                try? FileManager.default.removeItem(atPath: tempWav)
            }
        }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = ["-m", modelPath, "-f", tempWav, "-l", language, "--no-timestamps", "-nt"]
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        try proc.run()
        proc.waitUntilExit()

        guard proc.terminationStatus == 0 else {
            throw GlideError.executionFailed(pathway: .deterministicLocal, message: "whisper-cli exited with status \(proc.terminationStatus).")
        }
        let text = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return WhisperTranscriptionResult(
            text: text,
            language: language,
            latencyMs: GlideClock.monotonicMs() - start,
            rawAudioRetained: retainRawAudio
        )
    }

    /// Encodes mono 16kHz 16-bit PCM into a valid RIFF/WAVE binary buffer.
    public static func encodeWAV16kMono(samples: [Int16]) -> Data {
        let sampleRate: UInt32 = 16_000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        let dataSize: UInt32 = UInt32(samples.count * 2)
        let riffSize: UInt32 = 36 + dataSize

        var data = Data()
        data.append(contentsOf: "RIFF".utf8)
        var rSize = riffSize.littleEndian
        data.append(Data(bytes: &rSize, count: 4))
        data.append(contentsOf: "WAVE".utf8)
        data.append(contentsOf: "fmt ".utf8)
        var fmtSize = UInt32(16).littleEndian
        data.append(Data(bytes: &fmtSize, count: 4))
        var audioFormat = UInt16(1).littleEndian
        data.append(Data(bytes: &audioFormat, count: 2))
        var ch = channels.littleEndian
        data.append(Data(bytes: &ch, count: 2))
        var sr = sampleRate.littleEndian
        data.append(Data(bytes: &sr, count: 4))
        var br = byteRate.littleEndian
        data.append(Data(bytes: &br, count: 4))
        var ba = blockAlign.littleEndian
        data.append(Data(bytes: &ba, count: 2))
        var bps = bitsPerSample.littleEndian
        data.append(Data(bytes: &bps, count: 2))
        data.append(contentsOf: "data".utf8)
        var ds = dataSize.littleEndian
        data.append(Data(bytes: &ds, count: 4))
        samples.withUnsafeBufferPointer { ptr in
            if let base = ptr.baseAddress {
                data.append(UnsafeBufferPointer(start: UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self), count: samples.count * 2))
            }
        }
        return data
    }
}
