import AppKit
import CoreAudioTapKit
import Foundation
import OSLog

private final class EngineBox: @unchecked Sendable {
    let engine: SystemAudioTapEngine
    init(_ engine: SystemAudioTapEngine) { self.engine = engine }
}

struct DM7MeterSnapshot: Equatable {
    var spectrum = [Float](repeating: 0, count: DM7EQProcessor.rtaBinCount)
    var spectrumPeaks = [Float](repeating: 0, count: DM7EQProcessor.rtaBinCount)
    var inputPeaks: [Float] = [0, 0]
    var outputPeaks: [Float] = [0, 0]
    var gateGainReductionDB: Float = 0
    var compressorGainReductionDB: Float = 0
    var autoGainDB: Float = 0
    var outputClipped = false
}

@MainActor
final class DM7LiveMeters: ObservableObject {
    @Published private(set) var snapshot = DM7MeterSnapshot()

    func update(_ next: DM7MeterSnapshot) {
        if snapshot != next { snapshot = next }
    }
}

@MainActor
final class DM7EQDragPreview: ObservableObject {
    @Published var settings: DM7EQSettings?
}

@MainActor
final class SystemEQController: ObservableObject {
    private let audioLog = Logger(subsystem: "io.github.zachzedzach.dm7systemeq", category: "audio")
    private struct SavedBanks: Codable {
        var a: DM7EQSettings
        var b: DM7EQSettings
        var dynamics: DM7DynamicsSettings?
        var output: DM7OutputSettings?
        var scenes: [String: SavedScene]?
    }

    private struct SavedScene: Codable {
        var name: String
        var eq: DM7EQSettings
        var dynamics: DM7DynamicsSettings
        var output: DM7OutputSettings?
    }

    enum RunState: Equatable {
        case stopped
        case starting
        case running
        case stopping
        case failed(String)
    }

    @Published var settings: DM7EQSettings = .default {
        didSet {
            processor.update(settings: settings)
            guard !loadingDeviceProfile else { return }
            if currentScene == nil {
                if currentBank == "A" { bankA = settings } else { bankB = settings }
            }
            saveBanks()
        }
    }
    @Published var dynamicsSettings: DM7DynamicsSettings = .default {
        didSet {
            processor.update(dynamicsSettings: dynamicsSettings)
            if currentScene == nil {
                savedDynamics = dynamicsSettings
                saveBanks()
            }
        }
    }
    @Published var outputSettings: DM7OutputSettings = .default {
        didSet {
            processor.update(outputSettings: outputSettings)
            if currentScene == nil {
                savedOutput = outputSettings
                saveBanks()
            }
        }
    }
    @Published private(set) var currentBank = "A"
    @Published private(set) var currentScene: String?
    @Published private(set) var sceneNames: [String: String] = [:]
    @Published var rtaEnabled = true
    @Published var cueEnabled = false {
        didSet { processor.update(cueEnabled: cueEnabled) }
    }
    @Published private(set) var outputs: [AudioOutputDevice] = []
    @Published private(set) var selectedOutputUID: String?
    @Published private(set) var followsSystemOutput = true
    @Published private(set) var state: RunState = .stopped {
        didSet { audioLog.info("Audio route: \(self.statusText, privacy: .public)") }
    }
    let meters = DM7LiveMeters()
    let dragPreview = DM7EQDragPreview()

    func previewEQ(_ settings: DM7EQSettings) {
        processor.update(settings: settings)
        dragPreview.settings = settings
    }

    func finishEQPreview(_ next: DM7EQSettings) {
        settings = next
        dragPreview.settings = nil
    }

    private let processor = DM7EQProcessor()
    private var bankA = DM7EQSettings.default
    private var bankB = DM7EQSettings.default
    private var savedDynamics = DM7DynamicsSettings.default
    private var savedOutput = DM7OutputSettings.default
    private var scenes: [String: SavedScene] = [:]
    private var engine: SystemAudioTapEngine?
    private var spectrumTimer: Timer?
    private var wantsProcessing = false
    private var terminationCompletion: (() -> Void)?
    private var fadeTask: Task<Void, Never>?
    private var profileUID: String?
    private var profiles = DeviceEQProfiles()
    private var loadingDeviceProfile = false
    private var outputMonitor: AudioOutputMonitor?
    private var refreshTask: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?
    private var terminationObserver: NSObjectProtocol?

    var statusText: String {
        switch state {
        case .stopped: "READY"
        case .starting: "STARTING"
        case .running: "ON AIR"
        case .stopping: "STOPPING"
        case .failed: "NO AUDIO"
        }
    }
    var failureText: String? {
        if case let .failed(message) = state { return message }
        return nil
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: "dm7DeviceEQProfiles"),
           let saved = try? JSONDecoder().decode(DeviceEQProfiles.self, from: data) {
            profiles = saved
        }
        followsSystemOutput = UserDefaults.standard.object(forKey: "dm7FollowSystemOutput") as? Bool ?? true
        if !followsSystemOutput {
            selectedOutputUID = UserDefaults.standard.string(forKey: "dm7SelectedOutputUID")
        }
        if let data = UserDefaults.standard.data(forKey: "dm7SystemEQBanks"),
           let saved = try? JSONDecoder().decode(SavedBanks.self, from: data) {
            bankA = saved.a
            bankB = saved.b
            savedDynamics = saved.dynamics ?? .default
            savedOutput = saved.output ?? .default
            scenes = saved.scenes ?? [:]
            sceneNames = scenes.mapValues { $0.name }
            settings = bankA
            dynamicsSettings = savedDynamics
            outputSettings = savedOutput
        }
        processor.pauseAnalyzer()
        processor.update(settings: settings)
        processor.update(dynamicsSettings: dynamicsSettings)
        processor.update(outputSettings: outputSettings)
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushPendingBanks() }
        }
        refreshOutputs()
        outputMonitor = AudioOutputMonitor { [weak self] in
            MainActor.assumeIsolated { self?.scheduleOutputRefresh() }
        }
    }

    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
    }

    func selectBank(_ bank: String) {
        guard bank == "A" || bank == "B" else { return }
        let bankSettings = bank == "A" ? bankA : bankB
        guard currentBank != bank || currentScene != nil || settings != bankSettings else { return }
        currentScene = nil
        currentBank = bank
        settings = bank == "A" ? bankA : bankB
        dynamicsSettings = savedDynamics
        outputSettings = savedOutput
    }

    func saveScene(_ slot: String, name: String? = nil) {
        guard ["A", "B", "C", "D"].contains(slot) else { return }
        let requestedName = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let sceneName = requestedName.flatMap { $0.isEmpty ? nil : $0 } ?? scenes[slot]?.name ?? "Scene \(slot)"
        scenes[slot] = SavedScene(name: sceneName, eq: settings, dynamics: dynamicsSettings, output: outputSettings)
        sceneNames = scenes.mapValues { $0.name }
        currentScene = slot
        flushBanks()
    }

    func recallScene(_ slot: String) {
        guard let scene = scenes[slot] else { return }
        currentScene = slot
        settings = scene.eq
        dynamicsSettings = scene.dynamics
        outputSettings = scene.output ?? .default
    }

    private func scheduleOutputRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.refreshOutputs()
        }
    }

    func refreshOutputs() {
        do {
            let available = try AudioDevices.outputs().filter {
                !OutputDevicePolicy.isInternalTapDevice(uid: $0.uid)
            }
            let systemOutput = try AudioDevices.defaultOutput()
            outputs = available
            if !followsSystemOutput, !available.contains(where: { $0.uid == selectedOutputUID }) {
                setFollowSystemOutput(true)
            }
            let defaultUID = systemOutput.flatMap { device in
                available.contains(where: { $0.uid == device.uid }) ? device.uid : nil
            }
            let next = followsSystemOutput ? defaultUID : selectedOutputUID
            changeOutput(to: next)
        } catch {
            // Device enumeration can briefly fail while Bluetooth reconnects.
            audioLog.error("Output refresh failed: \(error.localizedDescription, privacy: .private)")
            scheduleOutputRefresh()
        }
    }

    func setFollowSystemOutput(_ follow: Bool) {
        followsSystemOutput = follow
        UserDefaults.standard.set(follow, forKey: "dm7FollowSystemOutput")
        if follow { refreshOutputs() }
    }

    func selectOutput(_ uid: String) {
        guard outputs.contains(where: { $0.uid == uid }) else { return }
        followsSystemOutput = false
        UserDefaults.standard.set(false, forKey: "dm7FollowSystemOutput")
        UserDefaults.standard.set(uid, forKey: "dm7SelectedOutputUID")
        changeOutput(to: uid)
    }

    private func changeOutput(to uid: String?) {
        guard selectedOutputUID != uid else {
            if state == .stopped { activateProfile(for: uid) }
            return
        }
        selectedOutputUID = uid
        switch state {
        case .running: stopEngine()
        case .starting, .stopping: break
        case .stopped, .failed:
            activateProfile(for: uid)
            if wantsProcessing { startEngine() }
        }
    }

    private func activateProfile(for uid: String?) {
        guard profileUID != uid else { return }
        if let preview = dragPreview.settings { finishEQPreview(preview) }
        flushBanks()
        let legacy = DeviceEQProfile(bankA: bankA, bankB: bankB, current: settings, bank: currentBank)
        profileUID = uid
        guard let uid else { return }
        let profile = profiles.profile(for: uid, legacy: legacy)
        loadingDeviceProfile = true
        bankA = profile.bankA
        bankB = profile.bankB
        currentBank = profile.bank == "B" ? "B" : "A"
        currentScene = nil
        settings = profile.current
        loadingDeviceProfile = false
        profiles.save(profile, for: uid)
        flushBanks()
    }

    func toggleProcessing() {
        if wantsProcessing { stop() } else { start() }
    }

    func start() {
        guard selectedOutputUID != nil else { return }
        wantsProcessing = true
        startEngine()
    }

    private func startEngine() {
        guard wantsProcessing, let uid = selectedOutputUID,
              state != .starting, state != .running, state != .stopping else { return }
        activateProfile(for: uid)
        state = .starting
        processor.armRouteStart(seconds: transitionSeconds)
        let newEngine = SystemAudioTapEngine(processor: processor)
        engine = newEngine
        let box = EngineBox(newEngine)
        DispatchQueue.global(qos: .userInitiated).async { [weak self, box] in
            do {
                try box.engine.start(outputUID: uid)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.state = .running
                    if !self.wantsProcessing || self.selectedOutputUID != uid {
                        self.stopEngine()
                    } else {
                        self.beginSpectrumPolling()
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.engine = nil
                    self.processor.pauseAnalyzer()
                    if !self.wantsProcessing || self.selectedOutputUID != uid {
                        self.state = .stopped
                        self.activateProfile(for: self.selectedOutputUID)
                        if self.wantsProcessing { self.startEngine() }
                        else { self.finishTerminationIfNeeded() }
                    } else {
                        self.wantsProcessing = false
                        self.state = .failed(error.localizedDescription)
                    }
                }
            }
        }
    }

    func stop() {
        wantsProcessing = false
        flushPendingBanks()
        if cueEnabled { cueEnabled = false }
        if state == .starting || state == .stopping { return }
        stopEngine()
    }

    private var transitionSeconds: Double {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: RouteFade.preferenceKey) != nil else {
            return RouteFade.defaultDuration
        }
        return RouteFade.duration(defaults.double(forKey: RouteFade.preferenceKey))
    }

    /// AppKit keeps the process alive until the tap has returned to direct audio.
    func prepareForTermination(completion: @escaping () -> Void) -> Bool {
        flushBanks()
        switch state {
        case .stopped, .failed: return false
        case .starting, .running, .stopping:
            terminationCompletion = completion
            stop()
            return true
        }
    }

    private func finishTerminationIfNeeded() {
        let completion = terminationCompletion
        terminationCompletion = nil
        completion?()
    }

    private func stopEngine() {
        guard state != .stopping else { return }
        guard let engine else {
            state = .stopped
            endSpectrumPolling()
            activateProfile(for: selectedOutputUID)
            if wantsProcessing { startEngine() }
            else { finishTerminationIfNeeded() }
            return
        }
        state = .stopping
        let seconds = transitionSeconds
        processor.fadeRouteToDry(seconds: seconds)
        fadeTask = Task { [weak self] in
            guard let self else { return }
            // A disconnected device may stop delivering callbacks. Bound the wait
            // so shutdown can still release the tap in that case.
            let deadline = ContinuousClock.now + .seconds(seconds + 1)
            while !self.processor.routeFadeFinished && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
            if self.processor.routeFadeFinished {
                // Let the last dry buffer reach the device before releasing the tap.
                try? await Task.sleep(for: .milliseconds(100))
            }
            self.fadeTask = nil
            self.engine = nil
            self.endSpectrumPolling()
            let box = EngineBox(engine)
            DispatchQueue.global(qos: .userInitiated).async { [weak self, box] in
                box.engine.stop()
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.state = .stopped
                    self.processor.pauseAnalyzer()
                    self.activateProfile(for: self.selectedOutputUID)
                    if self.wantsProcessing { self.startEngine() }
                    else { self.finishTerminationIfNeeded() }
                }
            }
        }
    }

    func flattenBands() {
        for index in settings.bands.indices { settings.bands[index].gain = 0 }
    }

    func responseDB(at frequency: Double) -> Double {
        DM7EQProcessor.responseDB(at: frequency, settings: settings, sampleRate: 48_000)
    }

    private func saveBanks() {
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.persistBanks()
            self?.pendingSave = nil
        }
    }

    private func flushPendingBanks() {
        if pendingSave != nil { flushBanks() }
    }

    private func flushBanks() {
        pendingSave?.cancel()
        pendingSave = nil
        persistBanks()
    }

    private func persistBanks() {
        if let profileUID {
            profiles.save(DeviceEQProfile(bankA: bankA, bankB: bankB, current: settings, bank: currentBank), for: profileUID)
            if let data = try? JSONEncoder().encode(profiles) {
                UserDefaults.standard.set(data, forKey: "dm7DeviceEQProfiles")
            }
        }
        let saved = SavedBanks(a: bankA, b: bankB, dynamics: savedDynamics, output: savedOutput, scenes: scenes)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: "dm7SystemEQBanks")
        }
    }

    private func beginSpectrumPolling() {
        endSpectrumPolling()
        let timer = Timer(timeInterval: 0.04, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollMeters() }
        }
        spectrumTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func pollMeters() {
        let input = processor.inputPeakSnapshot()
        let output = processor.peakSnapshot()
        let reduction = processor.dynamicsGainReductionSnapshot()
        // Stop publishing imperceptible decay changes once the display is still.
        func displayLevel(_ value: Float) -> Float {
            (value * 500).rounded() / 500
        }
        meters.update(DM7MeterSnapshot(
            spectrum: processor.spectrumSnapshot().map(displayLevel),
            spectrumPeaks: processor.spectrumPeakSnapshot().map(displayLevel),
            inputPeaks: [displayLevel(input.0), displayLevel(input.1)],
            outputPeaks: [displayLevel(output.0), displayLevel(output.1)],
            gateGainReductionDB: reduction.gate, compressorGainReductionDB: reduction.compressor,
            autoGainDB: (processor.currentAutoGainDB * 10).rounded() / 10,
            outputClipped: processor.outputIsClipping
        ))
    }

    private func endSpectrumPolling() {
        spectrumTimer?.invalidate()
        spectrumTimer = nil
        meters.update(DM7MeterSnapshot())
    }
}
