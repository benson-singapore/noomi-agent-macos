//
//  NoomiApp.swift
//  Noomi
//
//  Created by system on 17/12/26.
//

import SwiftUI

@main
struct NoomiApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        Settings { EmptyView() }
            .commands {
                CommandGroup(replacing: .appSettings) {
                    Button("设置…") { delegate.windows.showSettings() }
                        .keyboardShortcut(",")
                }
            }
    }
}
