import AVFoundation
import Foundation
import Synchronization
import WhisperKit

/// Transcribes languages that Apple's speech models lack (such as Latvian) with Whisper, on this Mac.
nonisolated enum WhisperTranscriptionService {
    /// Multilingual large-v3 turbo, compressed to about 630 MB. Smaller Whisper models transcribe Latvian poorly.
    private static let modelVariant = "openai_whisper-large-v3-v20240930_turbo_632MB"
    private static let modelRepo = "argmaxinc/whisperkit-coreml"
    private static let modelFolderKey = "whisperModelFolder"
    private static let installedMarker = ".murmur-installed"

    private typealias TranscriptionFailed = TranscriptionService.TranscriptionFailed

    @concurrent
    static func transcribe(
        fileURL: URL,
        locale: Locale,
        languageName: String,
        onProgress: @escaping @MainActor @Sendable (TranscriptionService.ProgressUpdate) -> Void
    ) async throws -> String {
        guard let languageCode = locale.language.languageCode?.identifier else {
            throw TranscriptionFailed(message: "\(languageName) speech models are not supported on this Mac.")
        }

        let modelFolder = try await ensureModel(languageName: languageName, onProgress: onProgress)
        try Task.checkCancellation()

        let whisper: WhisperKit
        do {
            // The first load compiles the model for this Mac's Neural Engine, which can take a minute.
            whisper = try await WhisperKit(
                WhisperKitConfig(
                    modelFolder: modelFolder.path,
                    tokenizerFolder: modelsBase,
                    verbose: false,
                    logLevel: .none,
                    prewarm: false,
                    load: true,
                    download: false
                )
            )
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TranscriptionFailed(message: "Could not load the \(languageName) speech model. \(error.localizedDescription)")
        }
        try Task.checkCancellation()

        let samples = try readSamples(from: fileURL)
        let durationSeconds = Double(samples.count) / Double(WhisperKit.sampleRate)
        let options = DecodingOptions(
            task: .transcribe,
            language: languageCode,
            usePrefillPrompt: true,
            detectLanguage: false,
            skipSpecialTokens: true,
            // VAD already cuts the audio into chunks of at most 30 seconds. Decoding them with timestamps lets
            // Whisper end a chunk early and skip the speech after an abrupt change of speaker.
            withoutTimestamps: true,
            // Split on pauses rather than fixed 30-second windows, which can drop speech at a window edge.
            chunkingStrategy: .vad
        )

        // Chunks are decoded in parallel, so segments arrive out of order. Keep them sorted by start time.
        let segments = Mutex<[TranscriptionSegment]>([])
        let latest = Mutex(LiveSnapshot())
        let cancelled = Mutex(false)
        await onProgress(.transcribing(text: nil, fraction: 0))
        let liveUpdates = TranscriptionService.publishLiveUpdates(read: { latest.withLock { $0 } }, onProgress: onProgress)
        defer { liveUpdates.cancel() }
        let progressBridge = ProgressBridge()
        progressBridge.attach(whisper.progress) { fraction in
            latest.withLock { $0.update(text: $0.text, fraction: fraction) }
        }
        defer { progressBridge.invalidate() }
        // With VAD chunking, WhisperKit reports segments only through this property, not the segmentCallback argument.
        whisper.segmentDiscoveryCallback = { discovered in
            let text = segments.withLock { all in
                all.append(contentsOf: discovered)
                all.sort { $0.start < $1.start }
                return all.map(\.text).joined()
            }
            latest.withLock { $0.update(text: text, fraction: nil) }
        }

        let results: [TranscriptionResult]
        do {
            results = try await withTaskCancellationHandler {
                try await whisper.transcribe(
                    audioArray: samples,
                    decodeOptions: options,
                    callback: { _ in cancelled.withLock { $0 } ? false : nil }
                )
            } onCancel: {
                cancelled.withLock { $0 = true }
            }
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TranscriptionFailed(message: "Could not transcribe this recording. \(error.localizedDescription)")
        }
        try Task.checkCancellation()

        let transcript = results
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !transcript.isEmpty else {
            throw TranscriptionFailed(message: "No speech was recognized. Check that \(languageName) matches the recording.")
        }
        return transcript
    }

    private static var modelsBase: URL {
        URL.applicationSupportDirectory.appending(path: "WhisperModels", directoryHint: .isDirectory)
    }

    private static func ensureModel(
        languageName: String,
        onProgress: @escaping @MainActor @Sendable (TranscriptionService.ProgressUpdate) -> Void
    ) async throws -> URL {
        if let path = UserDefaults.standard.string(forKey: modelFolderKey),
           FileManager.default.fileExists(atPath: (path as NSString).appendingPathComponent(installedMarker)) {
            return URL(filePath: path, directoryHint: .isDirectory)
        }

        await onProgress(.downloadingModel(nil))
        do {
            // An interrupted download resumes here: files that already finished are not fetched again.
            let folder = try await WhisperKit.download(
                variant: modelVariant,
                downloadBase: modelsBase,
                from: modelRepo
            ) { progress in
                let fraction = progress.isIndeterminate ? nil : progress.fractionCompleted
                Task { @MainActor in
                    onProgress(.downloadingModel(fraction))
                }
            }
            try Task.checkCancellation()
            FileManager.default.createFile(atPath: folder.appending(path: installedMarker).path, contents: nil)
            UserDefaults.standard.set(folder.path, forKey: modelFolderKey)
            return folder
        } catch {
            if Task.isCancelled { throw CancellationError() }
            throw TranscriptionFailed(
                message: "Could not download the \(languageName) speech model. Check your internet connection and try again."
            )
        }
    }

    /// Decodes the whole recording to 16 kHz mono samples, the only input Whisper accepts.
    private static func readSamples(from fileURL: URL) throws -> [Float] {
        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: fileURL)
        } catch {
            throw TranscriptionFailed(message: "Could not read this recording. Voice Memos usually export as M4A.")
        }
        guard let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: Double(WhisperKit.sampleRate),
            channels: 1,
            interleaved: false
        ) else {
            throw TranscriptionFailed(message: "Could not convert this recording for the speech model.")
        }
        let source = try FileAudioSource(file: audioFile, outputFormat: format)
        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(audioFile.length) * format.sampleRate / audioFile.processingFormat.sampleRate))
        while let buffer = source.next() {
            try Task.checkCancellation()
            guard let channel = buffer.floatChannelData?[0] else { continue }
            samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        }
        if let readError = source.readError {
            throw TranscriptionFailed(message: "Could not read this recording. \(readError.localizedDescription)")
        }
        return samples
    }
}
