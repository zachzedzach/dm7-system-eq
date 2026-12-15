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

    init() {
        if let url = Bundle.main.url(forResource: "AlloVariable", withExtension: "ttf") {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    var body: some Scene {
        Window("DM7 System EQ", id: "main") {
            MainView(audio: audio)
                .frame(minWidth: 1000, minHeight: 852)
                .preferredColorScheme(.dark)
                .onAppear { delegate.audio = audio }
        }
        .defaultSize(width: 1_056, height: 900)
        .windowResizability(.contentSize)
        .windowStyle(.hiddenTitleBar)
    }
}
