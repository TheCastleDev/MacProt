import SwiftUI

@main
struct MacProtApp: App {
    @StateObject private var model = ManagerModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .frame(minWidth: 880, minHeight: 620)
        }
        .commands {
            CommandMenu("MacProt") {
                Button("Volver a sondear la máquina") {
                    model.machine = MachineProbe.probe(settings: model.settings,
                                                       externalConfigPath: model.settings.efiConfigPath)
                    model.save()
                }
                Button("Limpiar log") { model.logLines.removeAll() }
            }
        }
    }
}
