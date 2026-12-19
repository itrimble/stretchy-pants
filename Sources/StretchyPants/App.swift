import StretchyCore
import SwiftUI

@main struct StretchyPantsApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        // Opening the app shows a window too: a crowded menu bar can hide the icon behind the notch.
        Window("Stretchy Pants", id: "main") {
            Panel(model: model).frame(width: 440).onAppear { NSApp.activate() }
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.presented)
        .defaultPosition(.top)      // it grows downwards as projects are listed

        MenuBarExtra {
            Panel(model: model).frame(width: 400)
        } label: {
            // The shape changes along with the number, so nothing depends on seeing a colour.
            Label(model.freeText, systemImage: model.isTight ? "exclamationmark.triangle.fill" : "figure.stand")
                .labelStyle(.titleAndIcon)
        }
        .menuBarExtraStyle(.window)
    }
}

enum Brand {
    static let navy = Color(red: 11 / 255, green: 31 / 255, blue: 75 / 255)
    static let blue = Color(red: 47 / 255, green: 107 / 255, blue: 255 / 255)
    static let yellow = Color(red: 255 / 255, green: 201 / 255, blue: 60 / 255)
    static let cream = Color(red: 255 / 255, green: 246 / 255, blue: 220 / 255)
}
