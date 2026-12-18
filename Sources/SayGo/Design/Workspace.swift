import SayGoCore
import SwiftUI

struct Workspace: View {
    @Bindable var studio: Studio
    var body: some View {
        Shell(studio: studio) {
            switch studio.page {
            case .home: Dashboard(studio: studio)
            case .tasks: TasksView(studio: studio, center: studio.tasks)
            case .history: HistoryView(studio: studio)
            case .services: ModelBoard(studio: studio)
            case .lab: LabView(studio: studio, lab: studio.lab)
            case .preferences: PreferencesView(studio: studio)
            }
        }
        .sheet(item: $studio.editor) { panel in
            ProfileEditor(studio: studio, panel: panel)
        }
        .sheet(isPresented: $studio.composingTask) { TaskComposer(studio: studio) }
        .environment(\.locale, Locale(identifier: studio.preferences.english ? "en_US" : "zh_CN"))
        .environment(\.typography, TypeScale(factor: studio.preferences.largeText ? 1.3 : 1))
        .preferredColorScheme(studio.preferences.theme.appearance)
    }
}

extension ThemeChoice {
    var appearance: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
