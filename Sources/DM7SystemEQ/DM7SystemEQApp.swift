import AppKit
import CoreText
import SwiftUI

@MainActor
final class DM7AppDelegate: NSObject, NSApplicationDelegate {
    weak var audio: SystemEQController?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let audio else { return .terminateNow }
        let waiting = audio.prepareForTermination {
            sender.reply(toApplicationShouldTerminate: true)
        }
        return waiting ? .terminateLater : .terminateNow
    }
}

@main
struct DM7SystemEQApp: App {
    @NSApplicationDelegateAdaptor(DM7AppDelegate.self) private var delegate
    @StateObject private var audio = SystemEQController()
    @StateObject private var sizing = ConsoleWindowSizing()

    init() {
        if let url = Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    var body: some Scene {
        Window("DM7 System EQ", id: "main") {
            ScaledConsoleView(audio: audio, sizing: sizing)
                .preferredColorScheme(.dark)
                .onAppear { delegate.audio = audio }
        }
        .defaultSize(width: 1_056, height: 900)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .windowArrangement) {
                Menu("Console Size") {
                    ForEach([0.8, 1.0, 1.2, 1.4], id: \.self) { scale in
                        Button {
                            sizing.setScale(scale)
                        } label: {
                            if abs(sizing.currentScale - scale) < 0.01 {
                                Label("\(Int(scale * 100))%", systemImage: "checkmark")
                            } else {
                                Text("\(Int(scale * 100))%")
                            }
                        }
                    }
                    Divider()
                    Button("Restore Original Size") { sizing.restoreOriginalSize() }
                }
            }
        }
    }
}
