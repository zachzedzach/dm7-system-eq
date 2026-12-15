import AppKit
import SwiftUI

enum DM7Palette {
    static let shell = Color(hex: 0x24252A)
    static let surface = Color(hex: 0x737F8C)
    static let panel = Color(hex: 0x637080)
    static let graph = Color(hex: 0x121317)
    static let separator = Color(hex: 0x96A0AA)
    static let muted = Color(hex: 0xCDD2D8)
    static let ink = Color(hex: 0xF1F2F3)
    static let green = Color(hex: 0x28E879)
    static let amber = Color(hex: 0xE9B34E)
    static let bandColors = DM7PerceptualColor.bandColors
}

struct MainView: View {
    @ObservedObject var audio: SystemEQController
    @State private var turnTarget: TurnTarget?
    @State private var selectedEQBand = 0
    @State private var heldTurnValue: Double?
    @State private var showLightSettings = false
    @State private var showTransitionSettings = false
    @AppStorage(RouteFade.preferenceKey) private var routeFadeSeconds = RouteFade.defaultDuration
    @AppStorage("dm7IndicatorBrightness") private var indicatorBrightness = 1.0

    var body: some View {
        GeometryReader { geometry in
            let referenceRatio = 1566.0 / 1334.0
            let width = min(geometry.size.width, geometry.size.height * referenceRatio)
            let height = width / referenceRatio
            let screenHeight = height * (980.0 / 1334.0)
            let railHeight = height * (130.0 / 1334.0)
            let encoderHeight = height - screenHeight - railHeight
            VStack(spacing: 0) {
                VStack(spacing: screenHeight * 0.004) {
                    topChannelTabs
                        .frame(height: screenHeight * 0.074)
                    titleBar
                        .frame(height: screenHeight * 0.09)
                    sceneStrip
                        .frame(height: screenHeight * 0.087)
                    HStack(spacing: 3) {
                        graphPanel
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        outputPanel
                            .frame(width: width * 0.30, height: nil)
                    }
                    .frame(maxHeight: .infinity)
                    PreviewSurface(preview: audio.dragPreview) { bandControls }
                        .frame(height: screenHeight * 0.143)
                    channelBank
                        .frame(height: screenHeight * 0.133)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, screenHeight * 0.004)
                .frame(height: screenHeight)
                .background(DM7Palette.shell)

                encoderNumberRail
                    .frame(height: railHeight)
                PreviewSurface(preview: audio.dragPreview) { encoderRow }
                    .frame(height: encoderHeight)
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(hex: 0x15171B))
        }
        .ignoresSafeArea(.container, edges: .top)
        .foregroundStyle(DM7Palette.ink)
        .preferredColorScheme(.dark)
        .onAppear {
            if !ProcessInfo.processInfo.arguments.contains("--start-stopped") { audio.start() }
        }
        .onDisappear { audio.stop() }
    }

    private var titleBar: some View {
        let canStop = audio.state == .running || audio.state == .starting
        return HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text("CH 1")
                    .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.bold))
                Text("SYSTEM OUT")
                    .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(width: 80)
            .frame(maxHeight: .infinity, alignment: .leading)
            .background(Color(hex: 0x168AC2))

            SignalSummaryTile(title: "DYN1", color: Color(hex: 0xEAA53D), active: audio.dynamicsSettings.gateEnabled, kind: .gate) {
                audio.dynamicsSettings.gateEnabled.toggle()
            }
            SignalSummaryTile(title: "EQ", color: DM7Palette.green, active: audio.settings.isEnabled, kind: .eq) {
                audio.settings.isEnabled.toggle()
            }
            SignalSummaryTile(title: "DYN2", color: Color(hex: 0x4D9CEB), active: audio.dynamicsSettings.compressorEnabled, kind: .compressor) {
                audio.dynamicsSettings.compressorEnabled.toggle()
            }

            Spacer(minLength: 4)
            HeaderValueControl(
                title: "DELAY",
                value: Binding(get: { audio.outputSettings.delayMS }, set: { audio.outputSettings.delayMS = $0 }),
                range: 0...500, decimals: 1, defaultValue: 0, unit: "ms", selection: $turnTarget
            )
            HeaderValueControl(
                title: "PAN",
                value: Binding(get: { audio.outputSettings.pan * 100 }, set: { audio.outputSettings.pan = $0 / 100 }),
                range: -100...100, decimals: 0, defaultValue: 0, unit: "%", selection: $turnTarget
            )
            HeaderValueControl(
                title: "FADER",
                value: Binding(get: { audio.outputSettings.gainDB }, set: { audio.outputSettings.gainDB = $0 }),
                range: -90...10, decimals: 1, defaultValue: 0, unit: "dB", selection: $turnTarget
            )
            Button { audio.cueEnabled.toggle() } label: {
                Text("CUE")
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(audio.cueEnabled ? Color(hex: 0x17202A) : DM7Palette.muted)
                    .frame(width: 32, height: 25)
                    .background(audio.cueEnabled ? DM7Palette.amber : Color(hex: 0x414850), in: RoundedRectangle(cornerRadius: 2))
            }
            .buttonStyle(.plain)
            .help("Listen to the unprocessed system mix on the selected output")
            .accessibilityLabel("Cue unprocessed mix")
            .accessibilityValue(audio.cueEnabled ? "On" : "Off")
            Button { audio.outputSettings.isEnabled.toggle() } label: {
                Text("ON")
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(audio.outputSettings.isEnabled ? Color(hex: 0x152019) : DM7Palette.muted)
                    .frame(width: 30, height: 25)
                    .background(audio.outputSettings.isEnabled ? DM7Palette.green : Color(hex: 0x414850), in: RoundedRectangle(cornerRadius: 2))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Output enabled")
            .accessibilityValue(audio.outputSettings.isEnabled ? "On" : "Off")

            HStack(spacing: 4) {
                Circle()
                    .fill(audio.state == .running ? DM7Palette.green : Color(hex: 0x7F888A))
                    .frame(width: 6, height: 6)
                Text(audio.statusText)
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(audio.state == .running ? DM7Palette.green : DM7Palette.muted)
            }
            Picker("Output device", selection: Binding(
                get: { audio.selectedOutputUID },
                set: { if let uid = $0 { audio.selectOutput(uid) } }
            )) {
                ForEach(audio.outputs, id: \.uid) { output in
                    Text(output.name).tag(Optional(output.uid))
                }
            }
            .labelsHidden()
            .frame(width: 145)
            .help("Each output remembers its own EQ")
            Button(action: audio.toggleProcessing) {
                HStack(spacing: 7) {
                    Image(systemName: canStop ? "stop.fill" : "play.fill")
                        .font(.system(size: 10, weight: .bold))
                    Text(canStop ? "STOP" : "START")
                        .font(.custom("Allo Variable", size: 10, relativeTo: .caption).weight(.bold))
                        .tracking(0.7)
                }
                .foregroundStyle(canStop ? Color.white : DM7Palette.ink)
                    .padding(.horizontal, 8)
                    .frame(height: 25)
                .background {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LinearGradient(
                            colors: canStop
                                ? [Color(hex: 0xDA4944), Color(hex: 0xA82625)]
                                : [Color(hex: 0x66788A), Color(hex: 0x465565)],
                            startPoint: .top, endPoint: .bottom
                        ))
                        .overlay(RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.white.opacity(0.22), lineWidth: 1))
                }
            }
            .buttonStyle(.plain)
            .disabled(audio.state == .stopping || (!canStop && audio.selectedOutputUID == nil))
            .opacity(audio.state == .stopping ? 0.6 : 1)
            .help(canStop ? "Stop system audio processing" : "Start system audio processing")
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(Color(hex: 0x34363D))
        .overlay(alignment: .bottom) { Rectangle().fill(DM7Palette.separator.opacity(0.7)).frame(height: 1) }
    }

    private var topChannelTabs: some View {
        GeometryReader { geometry in
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("DM7")
                        .font(.custom("Allo Variable", size: 11, relativeTo: .caption).weight(.bold))
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(timeline.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute().second())
                            .font(.custom("Allo Variable", size: 7, relativeTo: .caption).monospacedDigit())
                            .foregroundStyle(DM7Palette.muted)
                    }
                }
                .frame(width: geometry.size.width * 0.13, alignment: .leading)

                ForEach(0..<6, id: \.self) { group in
                    channelGroupTile(group, width: geometry.size.width * 0.082)
                }
                Spacer(minLength: 0)
                Button { showLightSettings.toggle() } label: {
                    Image(systemName: "sun.max")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 23, height: 22)
                }
                .buttonStyle(.borderless)
                .help("Indicator brightness")
                .accessibilityLabel("Indicator brightness")
                .popover(isPresented: $showLightSettings) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Indicator brightness").font(.headline)
                        Slider(value: $indicatorBrightness, in: 0...1)
                        Text("\(Int(indicatorBrightness * 100))%")
                            .font(.caption.monospacedDigit())
                    }
                    .padding(16)
                    .frame(width: 220)
                }
                Menu {
                    Button(audio.state == .running || audio.state == .starting ? "Stop processing" : "Start processing") {
                        audio.toggleProcessing()
                    }
                    .disabled(audio.state == .stopping || (audio.state != .running && audio.state != .starting && audio.selectedOutputUID == nil))
                    Button("Audio transition time…") { showTransitionSettings = true }
                    Section("Output device") {
                        Button {
                            audio.setFollowSystemOutput(!audio.followsSystemOutput)
                        } label: {
                            if audio.followsSystemOutput {
                                Label("Follow Mac output", systemImage: "checkmark")
                            } else {
                                Text("Follow Mac output")
                            }
                        }
                        ForEach(audio.outputs, id: \.uid) { output in
                            Button {
                                audio.selectOutput(output.uid)
                            } label: {
                                if audio.selectedOutputUID == output.uid {
                                    Label(output.name, systemImage: "checkmark")
                                } else {
                                    Text(output.name)
                                }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).frame(width: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Audio and output")
                .popover(isPresented: $showTransitionSettings) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Audio transition").font(.headline)
                        Text("Fade between direct playback and your settings on start and stop.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(value: Binding(
                            get: { log(RouteFade.duration(routeFadeSeconds)) },
                            set: { routeFadeSeconds = RouteFade.duration(exp($0)) }
                        ), in: log(RouteFade.minimumDuration)...log(RouteFade.maximumDuration))
                        HStack {
                            Text("20 ms")
                            Spacer()
                            Text(routeFadeSeconds < 1
                                 ? "\(Int((routeFadeSeconds * 1_000).rounded())) ms"
                                 : String(format: "%.2f s", routeFadeSeconds))
                                .monospacedDigit()
                            Spacer()
                            Text("5 s")
                        }
                        .font(.caption)
                        Button("Reset to 1 s") { routeFadeSeconds = RouteFade.defaultDuration }
                    }
                    .padding(16)
                    .frame(width: 270)
                }

                Menu {
                    Section("EQ banks") {
                        ForEach(["A", "B"], id: \.self) { bank in
                            Button {
                                audio.selectBank(bank)
                            } label: {
                                if audio.currentScene == nil && audio.currentBank == bank {
                                    Label("Bank \(bank)", systemImage: "checkmark")
                                } else {
                                    Text("Bank \(bank)")
                                }
                            }
                        }
                    }
                    Section("Scenes") {
                        ForEach(["A", "B", "C", "D"], id: \.self) { slot in
                            if let name = audio.sceneNames[slot] {
                                Button("Recall \(name)") { audio.recallScene(slot) }
                            } else {
                                Button("Store in \(slot)") { audio.saveScene(slot) }
                            }
                        }
                    }
                } label: {
                    Image(systemName: "square.grid.2x2.fill").font(.system(size: 10)).frame(width: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Banks and scenes")

                Menu {
                    Toggle("RTA", isOn: $audio.rtaEnabled)
                    Toggle("EQ", isOn: Binding(get: { audio.settings.isEnabled }, set: { audio.settings.isEnabled = $0 }))
                    Toggle("Gate", isOn: Binding(get: { audio.dynamicsSettings.gateEnabled }, set: { audio.dynamicsSettings.gateEnabled = $0 }))
                    Toggle("Compressor", isOn: Binding(get: { audio.dynamicsSettings.compressorEnabled }, set: { audio.dynamicsSettings.compressorEnabled = $0 }))
                } label: {
                    Image(systemName: "line.3.horizontal").font(.system(size: 10)).frame(width: 22)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Display and processing")
            }
            .padding(3)
            .background(Color(hex: 0x34363D))
            .overlay(Rectangle().stroke(DM7Palette.separator.opacity(0.55), lineWidth: 1))
        }
    }

    private func channelGroupTile(_ group: Int, width: CGFloat) -> some View {
        let first = group * 12 + 1
        let last = group * 12 + 12
        let label = group == 0 ? "Channel group 1 through 12, system output active" : "Inactive channel group \(first) through \(last)"
        return VStack(spacing: 2) {
            Group {
                if group == 0 {
                    LiveBridgeMeterBars(meters: audio.meters)
                } else {
                    BridgeMeterBars(level: 0)
                }
            }
            .frame(maxHeight: .infinity)
            Text("CH\(first)–\(last)")
                .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 3)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(Color(hex: group == 0 ? 0x485465 : 0x343941))
        .overlay {
            Rectangle().stroke(group == 0 ? Color(hex: 0x7ACCE8) : DM7Palette.separator.opacity(0.45), lineWidth: group == 0 ? 1.4 : 0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private var sceneStrip: some View {
        GeometryReader { geometry in
            HStack(spacing: 4) {
                Menu {
                    ForEach(["A", "B", "C", "D"], id: \.self) { slot in
                        if let name = audio.sceneNames[slot] {
                            Button("Recall \(slot) · \(name)") { audio.recallScene(slot) }
                        } else {
                            Button("Store in \(slot)") { audio.saveScene(slot) }
                        }
                    }
                } label: {
                    Text("LIBRARY")
                        .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(hex: 0x58606A))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                    .frame(minWidth: geometry.size.width * 0.07, maxWidth: geometry.size.width * 0.07, maxHeight: .infinity)
                ForEach(["A", "B", "C", "D"], id: \.self) { preset in
                    HStack(spacing: 2) {
                        Button {
                            if audio.sceneNames[preset] == nil { audio.saveScene(preset) }
                            else { audio.recallScene(preset) }
                        } label: {
                            HStack(spacing: 5) {
                                Text(preset)
                                    .foregroundStyle(Color(hex: 0xB8D3E5))
                                Text(audio.sceneNames[preset] ?? "Blank")
                                    .lineLimit(1)
                                    .foregroundStyle(DM7Palette.muted)
                            }
                            .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.semibold))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(audio.sceneNames[preset] == nil ? "Store current mix in \(preset)" : "Recall scene \(preset)")
                        Menu {
                            if audio.sceneNames[preset] != nil {
                                Button("Recall \(preset)") { audio.recallScene(preset) }
                                Button("Replace with current mix") { audio.saveScene(preset) }
                            } else {
                                Button("Store current mix") { audio.saveScene(preset) }
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7, weight: .bold))
                                .foregroundStyle(DM7Palette.muted)
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("Scene \(preset) options")
                    }
                    .frame(minWidth: geometry.size.width * 0.105, maxWidth: geometry.size.width * 0.105, maxHeight: .infinity)
                    .background(Color(hex: audio.currentScene == preset ? 0x52676A : 0x454B55))
                    .overlay(Rectangle().stroke(audio.currentScene == preset ? DM7Palette.green : Color(hex: 0x858C95).opacity(0.65), lineWidth: 1))
                }
                Text(audio.currentScene.map { "SCENE \($0)" } ?? "LIVE")
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                    .frame(minWidth: geometry.size.width * 0.06, maxWidth: geometry.size.width * 0.06, maxHeight: .infinity)
                    .background(Color(hex: 0x65717C))
                    .overlay(Rectangle().stroke(DM7Palette.separator, lineWidth: 1))
                Spacer(minLength: 0)
                DM7ConsoleWordmark()
                    .frame(width: geometry.size.width * 0.29, height: geometry.size.height - 8)
            }
            .padding(4)
            .background(Color(hex: 0x41454D))
            .overlay(Rectangle().stroke(DM7Palette.separator.opacity(0.5), lineWidth: 1))
        }
    }

    private var channelStrip: some View {
        HStack(spacing: 8) {
            ForEach(["BANK A", "BANK B"], id: \.self) { bank in
                Button { audio.selectBank(String(bank.last!)) } label: {
                    Text(bank)
                        .font(.custom("Allo Variable", size: 10, relativeTo: .caption).weight(.semibold))
                        .foregroundStyle(audio.currentBank == String(bank.last!) ? DM7Palette.ink : DM7Palette.muted)
                        .frame(width: 62, height: 29)
                        .background(audio.currentBank == String(bank.last!) ? Color(hex: 0x515A5C) : Color(hex: 0x353B3D), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(audio.currentBank == String(bank.last!) ? DM7Palette.green.opacity(0.75) : .clear, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(DM7Palette.separator).frame(width: 1, height: 22).padding(.horizontal, 3)
            Text("TYPE")
                .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(DM7Palette.muted)
            Text("PRECISE")
                .font(.custom("Allo Variable", size: 10, relativeTo: .caption).weight(.semibold))
                .padding(.horizontal, 10)
                .frame(height: 29)
                .background(Color(hex: 0x41484A), in: RoundedRectangle(cornerRadius: 3))
            AutoGainControl(meters: audio.meters, enabled: audio.settings.autoGainEnabled) {
                audio.settings.autoGainEnabled.toggle()
            }
            Spacer()
            SmallButton(title: "FLAT", action: audio.flattenBands)
            SmallButton(title: "RTA", active: audio.rtaEnabled) { audio.rtaEnabled.toggle() }
            SmallButton(title: "EQ", active: audio.settings.isEnabled) { audio.settings.isEnabled.toggle() }
        }
        .padding(.horizontal, 10)
        .frame(height: 44)
        .background(DM7Palette.panel, in: RoundedRectangle(cornerRadius: 5))
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(DM7Palette.separator.opacity(0.75), lineWidth: 1))
    }

    private var graphPanel: some View {
        VStack(spacing: 2) {
            channelStrip
            HStack(spacing: 3) {
                VStack(spacing: 4) {
                    Text("PRE EQ")
                        .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                        .tracking(0.2)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(DM7Palette.muted)
                    HStack(spacing: 3) {
                        LiveMeterRails(meters: audio.meters, input: true, width: 15)
                        PreviewSurface(preview: audio.dragPreview) {
                            DM7LevelFader(
                                title: "TRIM", accessibilityName: "Input trim",
                                range: -60...0, ticks: [0, -6, -12, -24, -40, -60],
                                value: displayEQ.inputTrimDB,
                                selected: turnTarget?.id == "input-trim",
                                onSelect: { turnTarget = inputTrimTarget },
                                onChange: { value in
                                    guard value != displayEQ.inputTrimDB else { return }
                                    var next = displayEQ
                                    next.inputTrimDB = min(max(value, -60), 0)
                                    audio.previewEQ(next)
                                },
                                onEnd: {
                                    if let next = audio.dragPreview.settings { audio.finishEQPreview(next) }
                                }
                            )
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.vertical, 5)
                .frame(width: 70)
                .background(Color(hex: 0x30343A))

                graphContents
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                PreviewSurface(preview: audio.dragPreview) {
                    DM7LevelFader(
                        title: "POST", accessibilityName: "Post EQ gain",
                        range: -20...20, ticks: [20, 10, 0, -10, -20],
                        value: displayEQ.postGainDB,
                        selected: turnTarget?.id == "post-gain",
                        onSelect: { turnTarget = postGainTarget },
                        onChange: { value in
                            guard value != displayEQ.postGainDB else { return }
                            var next = displayEQ
                            next.postGainDB = min(max(value, -20), 20)
                            audio.previewEQ(next)
                        },
                        onEnd: {
                            if let next = audio.dragPreview.settings { audio.finishEQPreview(next) }
                        }
                    )
                }
                .padding(.vertical, 5)
                .frame(width: 32)
                .background(Color(hex: 0x30343A))
                .help("Post EQ gain")
            }
        }
        .background(Color(hex: 0x30343A))
        .overlay(Rectangle().stroke(DM7Palette.green.opacity(0.9), lineWidth: 2))
    }

    private var graphContents: some View {
        VStack(spacing: 0) {
            LiveResponseGraph(
                meters: audio.meters,
                settings: audio.settings,
                rtaEnabled: audio.rtaEnabled,
                selectedBand: $selectedEQBand,
                onPreviewChange: { audio.previewEQ($0) },
                onSettingsChange: { audio.finishEQPreview($0) }
            )
            .padding(.horizontal, 5)
            .frame(maxHeight: .infinity)
            PreviewSurface(preview: audio.dragPreview) { edgeFilters }.frame(height: 53)
        }
        .background(DM7Palette.graph)
    }

    private var outputPanel: some View {
        GeometryReader { geometry in
            HStack(spacing: 3) {
                VStack(spacing: 3) {
                    DM7DynamicsPanel(
                        title: "DYN1", mode: "GATE", color: Color(hex: 0xEAA53D), gate: true,
                        settings: $audio.dynamicsSettings,
                        selection: $turnTarget,
                        meters: audio.meters
                    )
                        .frame(maxHeight: .infinity)
                    DM7DynamicsPanel(
                        title: "DYN2", mode: audio.dynamicsSettings.limiterMode ? "LIMITER" : "LEGACY COMP",
                        color: Color(hex: 0x4D9CEB), gate: false, limiter: audio.dynamicsSettings.limiterMode,
                        settings: $audio.dynamicsSettings,
                        selection: $turnTarget, meters: audio.meters,
                        onModeChange: { limiter in
                            if turnTarget?.id.hasPrefix("DYN2") == true { turnTarget = nil }
                            audio.dynamicsSettings.limiterMode = limiter
                        }
                    )
                        .frame(maxHeight: .infinity)
                }
                VStack(spacing: 4) {
                    Text("SYSTEM OUT")
                        .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.75)
                    Text(audio.statusText)
                        .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                        .foregroundStyle(audio.state == .running ? DM7Palette.green : DM7Palette.muted)
                    LiveMeterRails(meters: audio.meters, input: false, width: 18)
                    .frame(maxHeight: .infinity)
                    VStack(spacing: 3) {
                        ForEach(["CH", "MIX", "ST", "DCA"], id: \.self) { label in
                            Text(label)
                                .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(15, geometry.size.height * 0.045))
                                .background(Color(hex: 0x353B43))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Inactive channel function rail: channel, mix, stereo, DCA")
                }
                .padding(3)
                .frame(width: geometry.size.width * 0.25)
                .background(Color(hex: 0x555F6D))
                .overlay(Rectangle().stroke(DM7Palette.separator.opacity(0.7), lineWidth: 1))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var channelBank: some View {
        HStack(spacing: 3) {
            ForEach(1...12, id: \.self) { channel in
                VStack(alignment: .leading, spacing: 2) {
                    Text("CH \(channel)")
                        .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                        .foregroundStyle(channel == 1 ? Color.white.opacity(0.95) : DM7Palette.muted.opacity(0.7))
                    Spacer(minLength: 0)
                    Text(channel == 1 ? "SYSTEM OUT" : "ch \(channel)")
                        .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.65)
                        .foregroundStyle(channel == 1 ? .white : DM7Palette.muted.opacity(0.7))
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(maxHeight: .infinity)
                .background(channel == 1 ? Color(hex: 0x158DD0) : Color(hex: 0x41464D))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(channel == 1 ? Color(hex: 0xB644B5) : Color(hex: 0x37A9DB)).frame(height: 3)
                }
                .overlay(alignment: .trailing) { Rectangle().fill(channel == 1 ? DM7Palette.green : Color(hex: 0x8B997F)).frame(width: 3) }
                .opacity(channel == 1 ? 1 : 0.68)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(channel == 1 ? "Selected system output channel" : "Inactive reference channel \(channel)")
            }
        }
        .padding(3)
        .background(Color(hex: 0x30343A))
    }

    private var encoderNumberRail: some View {
        HStack(spacing: 0) {
            ForEach(1...13, id: \.self) { number in
                Text(number == 13 ? "T&T" : "\(number)")
                    .font(.custom("Allo Variable", size: 12, relativeTo: .caption).weight(.semibold).monospacedDigit())
                    .foregroundStyle(Color(hex: 0xB8B8BA))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .leading) {
                        Rectangle().fill(Color(hex: 0x68696D)).frame(width: 1)
                    }
            }
        }
        .padding(.horizontal, 9)
        .background(LinearGradient(
            colors: [Color(hex: 0x343437), Color(hex: 0x252529)],
            startPoint: .top, endPoint: .bottom
        ))
        .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0x939397)).frame(height: 2) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0x111216)).frame(height: 3) }
        .accessibilityHidden(true)
    }

    private var encoderRow: some View {
        HStack(spacing: 0) {
            ForEach(0..<12, id: \.self) { encoderIndex in
                let bandIndex = encoderIndex / 3
                let parameterIndex = encoderIndex % 3
                let band = displayEQ.bands[bandIndex]
                let label = ["Q", "FREQ", "GAIN"][parameterIndex]
                let value = encoderBinding(bandIndex: bandIndex, parameterIndex: parameterIndex)
                let range = encoderRange(bandIndex: bandIndex, parameterIndex: parameterIndex)
                let logarithmic = parameterIndex != 2
                let enabled = band.isEnabled

                DM7HardwareEncoder(
                    number: encoderIndex + 1,
                    label: label,
                    value: value,
                    range: range,
                    logarithmic: logarithmic,
                    color: DM7Palette.bandColors[bandIndex], bandIndex: bandIndex,
                    enabled: enabled,
                    defaultValue: bandTarget(bandIndex: bandIndex, parameterIndex: parameterIndex).defaultValue,
                    onSelect: { turnTarget = bandTarget(bandIndex: bandIndex, parameterIndex: parameterIndex) },
                    onEditingChanged: { editing in
                        if editing {
                            heldTurnValue = turnTarget?.value.wrappedValue
                        } else {
                            turnTarget = bandTarget(bandIndex: bandIndex, parameterIndex: parameterIndex)
                            heldTurnValue = nil
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if encoderIndex <= 11 {
                    Rectangle()
                        .fill(Color(hex: encoderIndex % 3 == 2 ? 0x737982 : 0x373A40))
                        .frame(width: encoderIndex % 3 == 2 ? 2 : 1)
                        .padding(.vertical, 12)
                }
            }
            DM7HardwareEncoder(
                number: 13, label: "TOUCH & TURN",
                value: turnTarget?.value ?? .constant(0),
                range: turnTarget?.range ?? 0...1,
                logarithmic: turnTarget?.logarithmic ?? false,
                color: Color(hex: 0x8DD5E6), enabled: turnTarget != nil,
                defaultValue: turnTarget?.defaultValue ?? 0,
                unit: turnTarget?.unit ?? "", decimals: turnTarget?.decimals ?? 1,
                targetLabel: turnTarget?.label ?? "Select a field", readoutValue: heldTurnValue
            )
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            LinearGradient(
                colors: [Color(hex: 0x3A3B40), Color(hex: 0x25262B), Color(hex: 0x34353A)],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0xA7ABB0)).frame(height: 2) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color(hex: 0x0D0E11)).frame(height: 5) }
    }

    private func encoderRange(bandIndex: Int, parameterIndex: Int) -> ClosedRange<Double> {
        switch parameterIndex {
        case 0: 0.1...10
        case 1: displayEQ.bands[bandIndex].kind.frequencyRange
        default: -20...20
        }
    }

    private func bandTarget(bandIndex: Int, parameterIndex: Int) -> TurnTarget {
        let kind = DM7BandKind.allCases[bandIndex]
        let defaults = DM7BandSettings.defaults(for: kind)
        let name = ["Q", "FREQ", "GAIN"][parameterIndex]
        return TurnTarget(
            id: "band-\(bandIndex)-\(name)", label: "Band \(bandIndex + 1) \(name)",
            value: encoderBinding(bandIndex: bandIndex, parameterIndex: parameterIndex),
            range: encoderRange(bandIndex: bandIndex, parameterIndex: parameterIndex),
            defaultValue: [defaults.q, defaults.frequency, defaults.gain][parameterIndex],
            logarithmic: parameterIndex != 2, unit: ["", "Hz", "dB"][parameterIndex],
            decimals: parameterIndex == 1 ? 0 : 1
        )
    }

    private var displayEQ: DM7EQSettings { audio.dragPreview.settings ?? audio.settings }

    private var postGainTarget: TurnTarget {
        TurnTarget(id: "post-gain", label: "POST GAIN", value: Binding(
            get: { displayEQ.postGainDB },
            set: { audio.settings.postGainDB = min(max($0, -20), 20) }
        ), range: -20...20, defaultValue: 0, unit: "dB", decimals: 1)
    }

    private var inputTrimTarget: TurnTarget {
        TurnTarget(id: "input-trim", label: "INPUT TRIM", value: Binding(
            get: { displayEQ.inputTrimDB },
            set: { audio.settings.inputTrimDB = min(max($0, -60), 0) }
        ), range: -60...0, defaultValue: 0, unit: "dB", decimals: 1)
    }

    private func encoderBinding(bandIndex: Int, parameterIndex: Int) -> Binding<Double> {
        Binding(
            get: {
                let band = displayEQ.bands[bandIndex]
                switch parameterIndex {
                case 0: return band.q
                case 1: return band.frequency
                default: return band.gain
                }
            },
            set: { newValue in
                var band = audio.settings.bands[bandIndex]
                switch parameterIndex {
                case 0: band.q = min(max(newValue, 0.1), 10)
                case 1:
                    let range = band.kind.frequencyRange
                    band.frequency = min(max(newValue, range.lowerBound), range.upperBound)
                default: band.gain = min(max(newValue, -20), 20)
                }
                audio.settings.bands[bandIndex] = band
            }
        )
    }

    private var edgeFilters: some View {
        HStack(spacing: 0) {
            EdgeFilterControl(
                title: "HPF",
                detail: "HIGH PASS",
                value: Binding(get: { displayEQ.highPass }, set: { audio.settings.highPass = $0 }),
                kind: .highPass, selection: $turnTarget
            )
            Rectangle().fill(DM7Palette.separator).frame(width: 1).padding(.vertical, 10)
            EdgeFilterControl(
                title: "LPF",
                detail: "LOW PASS",
                value: Binding(get: { displayEQ.lowPass }, set: { audio.settings.lowPass = $0 }),
                kind: .lowPass, selection: $turnTarget
            )
        }
        .frame(height: 53)
        .background(Color(hex: 0x586A82), in: RoundedRectangle(cornerRadius: 4))
    }

    private var bandControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(DM7BandKind.allCases) { kind in
                    BandControl(kind: kind, value: bandBinding(kind.id), selection: $turnTarget)
                        .simultaneousGesture(TapGesture().onEnded { selectedEQBand = kind.rawValue })
                    if kind != .treble {
                        Rectangle().fill(DM7Palette.separator.opacity(0.8)).frame(width: 1).padding(.vertical, 13)
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
        .background(Color(hex: 0x5B6E86))
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(DM7Palette.green.opacity(0.85), lineWidth: 2))
    }

    private var bottomStatus: some View {
        HStack(spacing: 7) {
            Text("DM7")
                .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.bold))
                .foregroundStyle(DM7Palette.amber)
            Text("SYSTEM EQ")
                .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.semibold))
                .tracking(0.7)
                .foregroundStyle(DM7Palette.muted)
            Spacer()
            if let failure = audio.failureText {
                Text(failure)
                    .font(.custom("Allo Variable", size: 9, relativeTo: .caption))
                    .foregroundStyle(Color(hex: 0xE88E7B))
            } else if audio.state == .stopped {
                Text("Start to route Mac audio through the EQ")
                    .font(.custom("Allo Variable", size: 9, relativeTo: .caption))
                    .foregroundStyle(DM7Palette.muted.opacity(0.8))
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 30)
        .background(Color(hex: 0x1E2325))
        .overlay(alignment: .top) { Rectangle().fill(DM7Palette.separator.opacity(0.7)).frame(height: 1) }
    }

    private func bandBinding(_ index: Int) -> Binding<DM7BandSettings> {
        Binding(
            get: { displayEQ.bands[index] },
            set: { audio.settings.bands[index] = $0 }
        )
    }
}

private struct DM7ConsoleWordmark: View {
    private static let artwork: NSImage? = {
        guard let url = Bundle.main.url(forResource: "DM7Wordmark", withExtension: "svg") else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        GeometryReader { geometry in
            HStack(spacing: 5) {
                Spacer(minLength: 0)
                Text("DIGITAL MIXING CONSOLE")
                    .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(Color(hex: 0xE2E3E4))
                if let artwork = Self.artwork {
                    Image(nsImage: artwork)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width * 0.50)
                }
            }
            .padding(.trailing, 10)
            .frame(maxHeight: .infinity)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("DM7 Compact digital mixing console")
    }
}

private struct SignalSummaryTile: View {
    enum Kind { case gate, eq, compressor }
    let title: String
    let color: Color
    let active: Bool
    let kind: Kind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title)
                    .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(active ? color : DM7Palette.muted)
                Canvas { context, size in
                    var line = Path()
                    switch kind {
                    case .gate:
                        line.move(to: CGPoint(x: 0, y: size.height * 0.9))
                        line.addLine(to: CGPoint(x: size.width * 0.48, y: size.height * 0.9))
                        line.addLine(to: CGPoint(x: size.width * 0.48, y: size.height * 0.58))
                        line.addLine(to: CGPoint(x: size.width, y: 0))
                    case .eq:
                        line.move(to: CGPoint(x: 0, y: size.height * 0.5))
                        line.addCurve(to: CGPoint(x: size.width, y: size.height * 0.5),
                                      control1: CGPoint(x: size.width * 0.4, y: size.height),
                                      control2: CGPoint(x: size.width * 0.6, y: size.height))
                    case .compressor:
                        line.move(to: CGPoint(x: 0, y: size.height))
                        line.addLine(to: CGPoint(x: size.width * 0.6, y: size.height * 0.25))
                        line.addLine(to: CGPoint(x: size.width, y: size.height * 0.08))
                    }
                    context.stroke(line, with: .color(color.opacity(active ? 1 : 0.35)), lineWidth: 1.2)
                }
                .frame(height: 13)
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .frame(width: 48)
            .frame(maxHeight: .infinity)
            .background(Color(hex: 0x20262B))
            .overlay(Rectangle().stroke(active ? color.opacity(0.8) : DM7Palette.separator.opacity(0.4), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(active ? "On" : "Off")
    }
}

private struct HeaderValueControl: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let decimals: Int
    let defaultValue: Double
    let unit: String
    @Binding var selection: TurnTarget?

    var body: some View {
        VStack(spacing: 1) {
            Text(title)
                .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                .foregroundStyle(DM7Palette.muted)
            TextField("", value: clampedValue, format: .number.precision(.fractionLength(decimals)))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.custom("Allo Variable", size: 9, relativeTo: .caption).monospacedDigit())
                .frame(width: 45, height: 17)
                .background(Color(hex: 0x242A30), in: RoundedRectangle(cornerRadius: 2))
        }
        .accessibilityLabel(title)
        .turnSelectable(TurnTarget(id: "output-\(title)", label: title, value: $value,
                                   range: range, defaultValue: defaultValue, unit: unit, decimals: decimals),
                        selection: $selection)
    }

    private var clampedValue: Binding<Double> {
        Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) })
    }
}

private struct DM7HardwareEncoder: View {
    let number: Int
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let logarithmic: Bool
    let color: Color
    var bandIndex: Int? = nil
    let enabled: Bool
    let defaultValue: Double
    @AppStorage("dm7IndicatorBrightness") private var brightness = 1.0
    var onSelect: (() -> Void)? = nil
    var onEditingChanged: ((Bool) -> Void)? = nil
    var unit: String? = nil
    var decimals = 1
    var targetLabel: String? = nil
    var readoutValue: Double? = nil
    @State private var dragStartNormalized: Double?

    private var scale: EncoderScale { EncoderScale(range: range, logarithmic: logarithmic) }
    private var normalizedValue: Double { scale.normalized(value) }

    private var shownValue: Double { readoutValue ?? value }
    private var angle: Double { -132 + scale.normalized(shownValue) * 264 }

    var body: some View {
        VStack(spacing: 3) {
            ZStack {
                DM7EncoderFace(angle: angle, color: color, brightness: enabled ? brightness : 0.3)
                    .equatable()
                if let bandIndex, enabled {
                    DM7BandLight(band: bandIndex, shape: .strip)
                        .frame(width: 36, height: 14)
                        .offset(y: 28)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: 76, height: 76)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { gesture in
                        guard enabled else { return }
                        if dragStartNormalized == nil {
                            dragStartNormalized = normalizedValue
                            onEditingChanged?(true)
                        }
                        let normalized = min(max((dragStartNormalized ?? normalizedValue) - Double(gesture.translation.height) / 125, 0), 1)
                        value = value(for: normalized)
                    }
                    .onEnded { _ in
                        if dragStartNormalized != nil { onEditingChanged?(false) }
                        dragStartNormalized = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                guard enabled else { return }
                value = defaultValue
                dragStartNormalized = nil
            })
            .simultaneousGesture(TapGesture().onEnded {
                if enabled { onSelect?() }
            })
            .accessibilityElement()
            .accessibilityLabel("Encoder \(number), \(label)")
            .accessibilityValue(accessibilityValue)
            .accessibilityHint("Drag to adjust. Double click to reset.")
            .accessibilityAdjustableAction { direction in
                guard enabled else { return }
                let increment = logarithmic ? 0.035 : 0.025
                switch direction {
                case .increment: value = value(for: normalizedValue + increment)
                case .decrement: value = value(for: normalizedValue - increment)
                @unknown default: break
                }
            }
            .opacity(enabled ? 1 : 0.42)

            VStack(spacing: 1) {
                Text(targetLabel ?? label)
                    .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(DM7Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Text(displayValue)
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).monospacedDigit())
                    .foregroundStyle(enabled ? DM7Palette.ink : DM7Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .accessibilityIdentifier("dm7-encoder-\(number)")
    }

    private var displayValue: String {
        if let unit {
            return String(format: "%.*f", decimals, shownValue) + (unit.isEmpty ? "" : " \(unit)")
        }
        return switch label {
        case "Q": String(format: "%.1f", shownValue)
        case "FREQ": String(format: "%.0f", shownValue)
        default: String(format: "%.1f dB", shownValue)
        }
    }

    private var accessibilityValue: String {
        if let unit { return String(format: "%.*f", decimals, shownValue) + " " + unit }
        return switch label {
        case "Q": String(format: "%.1f", shownValue)
        case "FREQ": String(format: "%.0f hertz", shownValue)
        default: String(format: "%.1f decibels", shownValue)
        }
    }

    private func value(for normalized: Double) -> Double {
        scale.value(at: normalized)
    }
}

private struct SmallButton: View {
    let title: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.bold))
                .tracking(0.5)
                .foregroundStyle(active ? Color(hex: 0x151A15) : DM7Palette.ink)
                .frame(width: 49, height: 28)
                .background(active ? DM7Palette.green : Color(hex: 0x404749), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
    }
}

private struct AutoGainControl: View {
    @ObservedObject var meters: DM7LiveMeters
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text("AUTO").font(.custom("Allo Variable", size: 9, relativeTo: .caption).weight(.bold))
                Text(enabled ? String(format: "%+.1f dB", meters.snapshot.autoGainDB) : "OFF")
                    .font(.custom("Allo Variable", size: 7, relativeTo: .caption).monospacedDigit())
            }
            .foregroundStyle(enabled ? Color(hex: 0x151A15) : DM7Palette.ink)
            .frame(width: 53, height: 28)
            .background(enabled ? DM7Palette.green : Color(hex: 0x404749), in: RoundedRectangle(cornerRadius: 3))
        }
        .buttonStyle(.plain)
        .help("Apply fixed EQ makeup gain")
        .accessibilityLabel("Automatic gain matching")
        .accessibilityValue(enabled ? "On" : "Off")
    }
}

private struct LegendMark: View {
    let color: Color
    let title: String
    var body: some View {
        HStack(spacing: 5) {
            Capsule().fill(color).frame(width: 15, height: 2)
            Text(title).font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.semibold)).tracking(0.3)
        }
        .foregroundStyle(DM7Palette.muted)
    }
}

private struct PreviewSurface<Content: View>: View {
    @ObservedObject var preview: DM7EQDragPreview
    @ViewBuilder let content: () -> Content
    var body: some View { content() }
}

private struct LiveResponseGraph: View {
    let meters: DM7LiveMeters
    let settings: DM7EQSettings
    let rtaEnabled: Bool
    @Binding var selectedBand: Int
    let onPreviewChange: (DM7EQSettings) -> Void
    let onSettingsChange: (DM7EQSettings) -> Void

    var body: some View {
        DM7ResponseGraph(
            settings: settings,
            meters: meters,
            rtaEnabled: rtaEnabled,
            selectedBand: $selectedBand,
            onPreviewChange: onPreviewChange,
            onSettingsChange: onSettingsChange
        )
    }
}

private struct LiveBridgeMeterBars: View {
    let meters: DM7LiveMeters
    var body: some View {
        DM7CompactLiveLayer(meters: meters, mode: .bridge)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityHidden(true)
    }
}

private struct BridgeMeterBars: View {
    let level: Float
    var body: some View {
        Canvas { context, size in
            let width = max(0, (size.width - 11) / 12)
            for index in 0..<12 {
                let x = CGFloat(index) * (width + 1)
                let bounds = CGRect(x: x, y: 0, width: width, height: size.height)
                context.fill(Path(bounds), with: .color(Color(hex: 0x27323A)))
                let height = size.height * max(index == 0 ? CGFloat(level) : 0, 0.08)
                let bar = CGRect(x: x, y: size.height - height, width: width, height: height)
                context.fill(Path(bar), with: .linearGradient(
                    Gradient(colors: [DM7Palette.green.opacity(0.8), Color(hex: 0xD5C34D)]),
                    startPoint: CGPoint(x: x, y: size.height), endPoint: CGPoint(x: x, y: size.height - height)
                ))
            }
        }
        .accessibilityHidden(true)
    }
}

private struct LiveMeterRails: View {
    let meters: DM7LiveMeters
    let input: Bool
    let width: CGFloat
    var body: some View {
        HStack(alignment: .bottom, spacing: input ? 2 : 3) {
            ForEach(0..<2) { channel in
                VStack(spacing: 3) {
                    Text(channel == 0 ? "L" : "R")
                        .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                        .foregroundStyle(DM7Palette.muted)
                    DM7MeterRailLayer(meters: meters, input: input, channel: channel)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: width)
            }
        }
    }
}

private struct LiveGainReductionMeter: View {
    let meters: DM7LiveMeters
    let gate: Bool
    let color: Color
    let enabled: Bool
    var body: some View {
        VStack(spacing: 3) {
            Text("GR")
                .font(.custom("Allo Variable", size: 6, relativeTo: .caption).weight(.bold))
                .foregroundStyle(DM7Palette.muted)
            DM7CompactLiveLayer(meters: meters, mode: .gain(gate: gate, enabled: enabled))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityLabel("Gain reduction")
        }
    }
}

private struct DM7DynamicsPanel: View {
    let title: String
    let mode: String
    let color: Color
    let gate: Bool
    var limiter = false
    @Binding var settings: DM7DynamicsSettings
    @Binding var selection: TurnTarget?
    let meters: DM7LiveMeters
    var onModeChange: ((Bool) -> Void)? = nil

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Button { enabled.wrappedValue.toggle() } label: {
                    Text(title)
                        .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.bold))
                        .padding(.horizontal, 7)
                        .frame(height: 19)
                        .background(color.opacity(enabled.wrappedValue ? 0.95 : 0.35), in: RoundedRectangle(cornerRadius: 2))
                        .foregroundStyle(Color(hex: 0x171B24))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(title) \(mode)")
                .accessibilityValue(enabled.wrappedValue ? "On" : "Off")

                if gate {
                    Text(mode)
                        .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                        .foregroundStyle(DM7Palette.muted)
                } else {
                    Menu {
                        Button("Legacy compressor") { onModeChange?(false) }
                        Button("Limiter") { onModeChange?(true) }
                    } label: {
                        Text(mode)
                            .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                            .foregroundStyle(DM7Palette.muted)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .accessibilityLabel("Dynamics type")
                }
                Spacer()
                Text(enabled.wrappedValue ? "ON" : "OFF")
                    .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                    .foregroundStyle(enabled.wrappedValue ? color : Color(hex: 0x949CA8))
            }
            HStack(spacing: 7) {
                DynamicsResponseGraph(
                    color: color,
                    isGate: gate,
                    thresholdDB: thresholdTarget.value.wrappedValue,
                    secondary: limiter ? 1_000_000 : secondaryTarget.value.wrappedValue,
                    onSelect: { isSecondary in
                        selection = isSecondary ? secondaryTarget : thresholdTarget
                    },
                    hasSecondary: !limiter
                )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                LiveGainReductionMeter(meters: meters, gate: gate, color: color, enabled: enabled.wrappedValue)
                    .frame(width: 26)
            }
            HStack(spacing: 3) {
                DynamicsField(target: thresholdTarget, selection: $selection)
                if !limiter {
                    DynamicsField(target: secondaryTarget, selection: $selection)
                    DynamicsField(target: target(.attack), selection: $selection)
                }
                DynamicsField(target: target(.release), selection: $selection)
                if !gate {
                    DynamicsField(target: target(.makeup), selection: $selection)
                }
            }
            .opacity(enabled.wrappedValue ? 1 : 0.52)
        }
        .padding(4)
        .background(Color(hex: 0x46546A), in: RoundedRectangle(cornerRadius: 2))
        .overlay(RoundedRectangle(cornerRadius: 2).stroke(DM7Palette.separator.opacity(0.7), lineWidth: 1))
        .accessibilityElement(children: .contain)
    }

    private var enabled: Binding<Bool> { gate ? $settings.gateEnabled : $settings.compressorEnabled }
    private var thresholdTarget: TurnTarget { target(.threshold) }
    private var secondaryTarget: TurnTarget { target(.secondary) }
    private func target(_ parameter: DynamicsParameter) -> TurnTarget {
        DynamicsTurnTargets.target(parameter, mode: gate ? .gate : limiter ? .limiter : .compressor, settings: $settings)
    }
}

private struct DynamicsResponseGraph: View {
    let color: Color
    let isGate: Bool
    let thresholdDB: Double
    let secondary: Double
    let onSelect: (Bool) -> Void
    let hasSecondary: Bool

    private func handles(in size: CGSize) -> [(CGPoint, String)] {
        let threshold = min(max(thresholdDB, -60), 0)
        let x = size.width * CGFloat((threshold + 60) / 60)
        func y(_ db: Double) -> CGFloat {
            size.height * CGFloat(1 - (min(max(db, -60), 0) + 60) / 60)
        }
        let point = CGPoint(x: x, y: y(threshold))
        let second = isGate
            ? CGPoint(x: x, y: y(threshold - secondary))
            : CGPoint(x: size.width, y: y(threshold + (0 - threshold) / max(secondary, 1)))
        return [(point, "T"), (second, "R")]
    }

    var body: some View {
        Canvas { context, size in
            let bounds = CGRect(origin: .zero, size: size)
            context.fill(Path(bounds), with: .color(Color(hex: 0x202536)))
            for column in 0...6 {
                let x = size.width * CGFloat(column) / 6
                var line = Path()
                line.move(to: CGPoint(x: x, y: 0))
                line.addLine(to: CGPoint(x: x, y: size.height))
                context.stroke(line, with: .color(Color(hex: 0x465064).opacity(0.8)), lineWidth: 0.6)
            }
            for row in 0...4 {
                let y = size.height * CGFloat(row) / 4
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(Color(hex: 0x465064).opacity(0.8)), lineWidth: 0.6)
            }
            let threshold = min(max(thresholdDB, -60), 0)
            let thresholdX = size.width * CGFloat((threshold + 60) / 60)
            func y(_ db: Double) -> CGFloat {
                size.height * CGFloat(1 - (min(max(db, -60), 0) + 60) / 60)
            }
            var response = Path()
            let handles = handles(in: size)
            if isGate {
                let closed = CGPoint(x: thresholdX, y: y(threshold - secondary))
                let open = CGPoint(x: thresholdX, y: y(threshold))
                response.move(to: CGPoint(x: 0, y: size.height))
                response.addLine(to: closed)
                response.addLine(to: open)
                response.addLine(to: CGPoint(x: size.width, y: 0))
            } else {
                let ratio = max(secondary, 1)
                let point = CGPoint(x: thresholdX, y: y(threshold))
                let end = CGPoint(x: size.width, y: y(threshold + (0 - threshold) / ratio))
                response.move(to: CGPoint(x: 0, y: size.height))
                response.addLine(to: point)
                response.addLine(to: end)
            }
            var fill = response
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .color(color.opacity(0.18)))
            context.stroke(response, with: .color(color.opacity(0.84)), lineWidth: 1.8)
            for (point, label) in handles {
                let marker = Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12))
                context.fill(marker, with: .color(color))
                context.stroke(marker, with: .color(Color(hex: 0x333A45)), lineWidth: 1)
                context.draw(Text(label).font(.system(size: 6, weight: .bold)).foregroundColor(Color(hex: 0x1A2028)), at: point)
            }
        }
        .overlay {
            GeometryReader { geometry in
                let points = handles(in: geometry.size)
                ForEach(Array(points.enumerated()), id: \.offset) { index, handle in
                    if index == 0 || hasSecondary {
                        Button { onSelect(index == 1) } label: {
                            Color.clear.frame(width: 20, height: 20).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .position(handle.0)
                        .accessibilityLabel(index == 0 ? "Select threshold" : isGate ? "Select range" : "Select ratio")
                    }
                }
            }
        }
        .accessibilityLabel(isGate ? "Gate response curve" : "Compressor response curve")
    }
}

private struct DynamicsField: View {
    let target: TurnTarget
    @Binding var selection: TurnTarget?
    @State private var editing = false
    @FocusState private var editingFocused: Bool

    var body: some View {
        Button {
            selection = target
        } label: {
        VStack(alignment: .leading, spacing: 1) {
            Text(target.label.components(separatedBy: " ").last ?? target.label)
                .font(.custom("Allo Variable", size: 5, relativeTo: .caption).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(DM7Palette.muted)
            Text(target.value.wrappedValue, format: .number.precision(.fractionLength(target.decimals)))
                .font(.custom("Allo Variable", size: 7, relativeTo: .caption).monospacedDigit())
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .trailing)
                .background(Color(hex: 0x292F3A), in: RoundedRectangle(cornerRadius: 2))
                .overlay(alignment: .bottom) { Rectangle().fill(DM7Palette.separator.opacity(0.65)).frame(height: 1) }
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(target.label)
        .accessibilityValue(String(format: "%.*f %@", target.decimals, target.value.wrappedValue, target.unit))
        .simultaneousGesture(TapGesture(count: 2).onEnded { beginEditing() })
        .contextMenu { Button("Edit value") { beginEditing() } }
        .overlay {
            if selection?.id == target.id {
                RoundedRectangle(cornerRadius: 3)
                    .stroke(Color(hex: 0x8DD5E6), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .popover(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 10) {
                Text(target.label + " · " + target.unit).font(.headline)
                TextField("Value", value: clampedValue, format: .number.precision(.fractionLength(target.decimals)))
                    .textFieldStyle(.roundedBorder)
                    .focused($editingFocused)
                    .onSubmit { editing = false }
                Button("Done") { editing = false }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
            .frame(width: 170)
            .onAppear { editingFocused = true }
        }
    }

    private func beginEditing() {
        selection = target
        editing = true
    }

    private var clampedValue: Binding<Double> {
        Binding(get: { target.value.wrappedValue }, set: {
            target.value.wrappedValue = min(max($0, target.range.lowerBound), target.range.upperBound)
        })
    }
}

private struct EdgeFilterControl: View {
    let title: String
    let detail: String
    @Binding var value: DM7EdgeFilter
    let kind: DM7EdgeKind
    @Binding var selection: TurnTarget?

    var body: some View {
        HStack(spacing: 12) {
            Button { value.isEnabled.toggle() } label: {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(value.isEnabled ? DM7Palette.green : Color(hex: 0x8894A1))
                        .frame(width: 7, height: 7)
                    Text(title)
                        .font(.custom("Allo Variable", size: 10, relativeTo: .caption).weight(.bold))
                }
                .frame(width: 55, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                Text("SLOPE")
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(DM7Palette.muted)
                Picker("Slope", selection: $value.slope) {
                    ForEach(kind.slopes) { slope in Text(slope.label).tag(slope) }
                }
                .labelsHidden()
                .frame(width: 92)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("FREQUENCY")
                    .font(.custom("Allo Variable", size: 8, relativeTo: .caption).weight(.semibold))
                    .tracking(0.6)
                    .foregroundStyle(DM7Palette.muted)
                HStack(spacing: 5) {
                    TextField("", value: clampedFrequency, format: .number.precision(.fractionLength(0)))
                        .textFieldStyle(.plain)
                        .multilineTextAlignment(.trailing)
                        .font(.custom("Allo Variable", size: 11, relativeTo: .caption).monospacedDigit())
                        .padding(.horizontal, 7)
                        .frame(width: 67, height: 25)
                        .background(Color(hex: 0x252B2D), in: RoundedRectangle(cornerRadius: 3))
                        .overlay(RoundedRectangle(cornerRadius: 3).stroke(DM7Palette.separator, lineWidth: 1))
                    Text("Hz").font(.custom("Allo Variable", size: 9, relativeTo: .caption)).foregroundStyle(DM7Palette.muted)
                }
            }
            .turnSelectable(TurnTarget(id: "edge-\(title)", label: "\(title) FREQ", value: clampedFrequency,
                                       range: kind.frequencyRange, defaultValue: kind == .highPass ? 30 : 18_000,
                                       logarithmic: true, unit: "Hz", decimals: 0), selection: $selection)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .opacity(value.isEnabled ? 1 : 0.55)
    }

    private var clampedFrequency: Binding<Double> {
        Binding(get: { value.frequency }, set: {
            value.frequency = min(max($0, kind.frequencyRange.lowerBound), kind.frequencyRange.upperBound)
        })
    }
}

private struct BandControl: View {
    let kind: DM7BandKind
    @Binding var value: DM7BandSettings
    @Binding var selection: TurnTarget?
    private var color: Color { DM7Palette.bandColors[kind.rawValue] }
    private let activeButton = Color(hex: 0x8DD5E6)
    private let inactiveButton = Color(hex: 0x46576D)
    private var shelfSelected: Bool { value.shape != .bell }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                if kind == .bass || kind == .treble {
                    Button {
                        value.shape = value.shape == .bell
                            ? (kind == .bass ? .lowShelf : .highShelf)
                            : .bell
                    } label: {
                        ShelfShapeIcon(shape: kind == .bass ? .lowShelf : .highShelf,
                                       color: shelfSelected ? Color(hex: 0x243B43) : DM7Palette.ink)
                            .frame(width: 24, height: 19)
                            .padding(.horizontal, 4)
                            .background(shelfSelected ? activeButton : inactiveButton, in: RoundedRectangle(cornerRadius: 2))
                    }
                    .buttonStyle(.plain)
                    .help(value.shape == .bell ? "Switch to shelf" : "Switch to peaking")
                    .accessibilityLabel("Band \(kind.rawValue + 1) shelf")
                    .accessibilityValue(shelfSelected ? "Shelf on" : "Shelf off")
                } else {
                    Color.clear.frame(width: 32, height: 19).accessibilityHidden(true)
                }
                Spacer(minLength: 1)
                VStack(spacing: 1) {
                    Text("\(kind.rawValue + 1)")
                        .font(.custom("Allo Variable", size: 13, relativeTo: .subheadline).weight(.bold))
                        .foregroundStyle(DM7Palette.ink)
                    Rectangle().fill(color).frame(width: 16, height: 2)
                }
                .accessibilityLabel("Band \(kind.rawValue + 1), \(kind.name)")
                Spacer(minLength: 1)
                Button { value.isEnabled.toggle() } label: {
                    Text("BYPASS")
                        .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                        .tracking(0.25)
                        .foregroundStyle(value.isEnabled ? DM7Palette.ink : Color(hex: 0x243B43))
                        .padding(.horizontal, 6)
                        .frame(height: 21)
                        .background(value.isEnabled ? inactiveButton : activeButton, in: RoundedRectangle(cornerRadius: 3))
                }
                .buttonStyle(.plain)
                .help("Band \(kind.rawValue + 1) bypass")
                .accessibilityLabel(value.isEnabled ? "Bypass band \(kind.rawValue + 1)" : "Enable band \(kind.rawValue + 1)")
                .accessibilityValue(value.isEnabled ? "Bypass off" : "Bypass on")
            }
            .frame(maxHeight: .infinity)

            HStack(spacing: 5) {
                parameterField("Q", value: qBinding, format: .number.precision(.fractionLength(1)))
                parameterField("FREQ", value: clampedFrequency, format: .number.precision(.fractionLength(0)))
                parameterField("GAIN", value: gainBinding, format: .number.precision(.fractionLength(1)))
            }
            .frame(maxHeight: .infinity)
            .opacity(value.isEnabled ? 1 : 0.42)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(hex: 0x62758D))
    }

    private func parameterField(_ title: String, value binding: Binding<Double>, format: FloatingPointFormatStyle<Double>, enabled: Bool = true) -> some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.custom("Allo Variable", size: 7, relativeTo: .caption).weight(.bold))
                .foregroundStyle(DM7Palette.muted)
            TextField("", value: binding, format: format)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.custom("Allo Variable", size: 10, relativeTo: .caption).weight(.semibold).monospacedDigit())
                .frame(height: 15)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 2)
        .background(Color(hex: 0x252C35), in: RoundedRectangle(cornerRadius: 2))
        .overlay(alignment: .bottom) { Rectangle().fill(color).frame(height: 2).padding(.horizontal, 3) }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.42)
        .turnSelectable(bandTarget(title, value: binding), selection: $selection)
    }

    private func bandTarget(_ title: String, value: Binding<Double>) -> TurnTarget {
        let defaults = DM7BandSettings.defaults(for: kind)
        let range: ClosedRange<Double> = title == "Q" ? 0.1...10 : title == "FREQ" ? kind.frequencyRange : -20...20
        let initial = title == "Q" ? defaults.q : title == "FREQ" ? defaults.frequency : defaults.gain
        return TurnTarget(id: "band-\(kind.rawValue)-\(title)", label: "Band \(kind.rawValue + 1) \(title)",
                          value: value, range: range, defaultValue: initial, logarithmic: title != "GAIN",
                          unit: title == "FREQ" ? "Hz" : title == "GAIN" ? "dB" : "",
                          decimals: title == "FREQ" ? 0 : 1)
    }

    private var qBinding: Binding<Double> {
        Binding(get: { value.q }, set: { value.q = min(max($0, 0.1), 10) })
    }
    private var gainBinding: Binding<Double> {
        Binding(get: { value.gain }, set: { value.gain = min(max($0, -20), 20) })
    }

    private var clampedFrequency: Binding<Double> {
        Binding(get: { value.frequency }, set: { value.frequency = min(max($0, kind.frequencyRange.lowerBound), kind.frequencyRange.upperBound) })
    }
}

private struct ShelfShapeIcon: View {
    let shape: DM7BandKind.Shape
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            if shape != .bell {
                let mirrored = shape == .highShelf
                func x(_ fraction: CGFloat) -> CGFloat {
                    mirrored ? size.width * (1 - fraction) : size.width * fraction
                }
                let middle = size.height / 2
                path.move(to: CGPoint(x: x(0.12), y: middle))
                path.addLine(to: CGPoint(x: x(0.43), y: middle))
                for edge in [size.height * 0.23, size.height * 0.77] {
                    path.move(to: CGPoint(x: x(0.43), y: middle))
                    path.addQuadCurve(to: CGPoint(x: x(0.72), y: edge), control: CGPoint(x: x(0.60), y: middle))
                    path.addLine(to: CGPoint(x: x(0.88), y: edge))
                }
            } else {
                path.move(to: CGPoint(x: 3, y: size.height / 2))
                path.addCurve(to: CGPoint(x: size.width - 3, y: size.height / 2), control1: CGPoint(x: size.width * 0.35, y: size.height * 0.12), control2: CGPoint(x: size.width * 0.65, y: size.height * 0.12))
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.7, lineCap: .round))
        }
    }
}

private extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}
