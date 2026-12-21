import AVFoundation
import Observation
import Speech

/// Turns what you say into text for the coach, on the phone only: the audio never leaves it.
@MainActor
@Observable
final class SpeechInput {
    private(set) var isListening = false
    /// Why listening couldn't start, to show in an alert.
    var problem: String?

    /// How long a pause ends the sentence.
    static let pause: Duration = .seconds(2)

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var silence: Task<Void, Never>?
    private var starting = false
    /// Counts sessions, so a late result from one that ended is ignored.
    private var session = 0

    /// Listens until you pause or `stop` is called. `heard` gets the words so far; `finished` runs only after a pause.
    func start(heard: @escaping (String) -> Void, finished: @escaping () -> Void) async {
        guard !isListening, !starting else { return }
        starting = true
        session += 1
        let current = session
        defer { starting = false }
        guard await Self.speechAllowed(), await AVAudioApplication.requestRecordPermission() else {
            problem = "Turn on Microphone and Speech Recognition for Tally in Settings to talk to the coach."
            return
        }
        // Left the coach while the permission question was up.
        guard current == session else { return }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            problem = "Speech recognition isn't available on this phone right now. You can still type."
            return
        }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = true
            request.shouldReportPartialResults = true
            // Names it would otherwise mishear.
            request.contextualStrings = (FoodDatabase.shared?.chains ?? []).prefix(100).map(\.name)
            let format = engine.inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else { throw CocoaError(.featureUnsupported) }
            Self.feed(request, from: engine.inputNode, format: format)
            engine.prepare()
            try engine.start()
            self.request = request
            isListening = true
            recognition = Self.recognize(request, with: recognizer) { [weak self] words, ended in
                guard let self, self.session == current, self.isListening else { return }
                if let words, !words.isEmpty {
                    heard(words)
                    self.silence?.cancel()
                    self.silence = Task {
                        try? await Task.sleep(for: Self.pause)
                        guard !Task.isCancelled, self.session == current else { return }
                        self.stop()
                        finished()
                    }
                } else if ended {
                    self.stop()
                }
            }
        } catch {
            stop()
            problem = "The microphone couldn't start. You can still type."
        }
    }

    /// Stops listening and keeps the words heard so far.
    func stop() {
        session += 1
        silence?.cancel()
        silence = nil
        guard request != nil || engine.isRunning else {
            isListening = false
            return
        }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        recognition?.cancel()
        request = nil
        recognition = nil
        isListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // The callbacks below arrive on audio and speech threads, so they're made outside the main actor.

    private nonisolated static func speechAllowed() async -> Bool {
        await withCheckedContinuation { answer in
            SFSpeechRecognizer.requestAuthorization { answer.resume(returning: $0 == .authorized) }
        }
    }

    private nonisolated static func feed(_ request: SFSpeechAudioBufferRecognitionRequest, from node: AVAudioInputNode,
                                         format: AVAudioFormat) {
        // A tap left from a start that failed would crash the next one.
        node.removeTap(onBus: 0)
        nonisolated(unsafe) let request = request
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
    }

    private nonisolated static func recognize(
        _ request: SFSpeechAudioBufferRecognitionRequest, with recognizer: SFSpeechRecognizer,
        update: @escaping @MainActor @Sendable (String?, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let words = result?.bestTranscription.formattedString
            let ended = error != nil || result?.isFinal == true
            Task { @MainActor in update(words, ended) }
        }
    }
}
