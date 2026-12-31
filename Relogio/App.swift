import SwiftUI

@main
struct MicRelogioApp: App {
    @StateObject private var mic = Microfone.unico
    @Environment(\.scenePhase) private var fase

    var body: some Scene {
        WindowGroup {
            Tela().environmentObject(mic)
                .onAppear { mic.apareceu() }
        }
        .onChange(of: fase) { _, nova in
            if nova == .active { mic.apareceu() }
            mic.mudouEstado(nova == .active ? "ativo" : nova == .inactive ? "inativo" : "fundo")
        }
    }
}

struct Tela: View {
    @EnvironmentObject var mic: Microfone

    private var ouvindo: Bool { mic.ligado && mic.situacao.transmitindo }
    private var mudo: Bool { mic.ligado && mic.situacao.mudo }

    private var texto: String {
        if !mic.aviso.isEmpty { return mic.aviso }
        if !mic.ligado { return String(localized: "Off: tap to turn on") }
        if mudo { return String(localized: "Muted: tap to talk") }
        if !mic.situacao.conectado { return String(localized: "Looking for your Mac") }
        return ouvindo ? String(localized: "Your Mac is listening: tap to mute") : String(localized: "Ready: listens when your Mac needs it")
    }

    private var icone: String { !mic.ligado ? "power" : mudo ? "mic.slash.fill" : ouvindo ? "mic.fill" : "mic" }
    private var cor: Color { !mic.ligado ? .gray.opacity(0.4) : mudo ? .orange : ouvindo ? .red : .blue }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Button(action: mic.tocar) {
                    Image(systemName: icone)
                        .font(.system(size: 34))
                        .frame(width: 84, height: 84)
                        .background(Circle().fill(cor))
                        .overlay(Circle().stroke(.white.opacity(0.6), lineWidth: ouvindo ? CGFloat(mic.nivel) * 14 : 0))
                }
                .buttonStyle(.plain)
                .disabled(mic.ligado && !mic.situacao.emUso && !mudo)
                .accessibilityLabel(texto)
                Text(texto).font(.footnote).multilineTextAlignment(.center)
                Toggle("Echo filter", isOn: $mic.filtroDeEco)
                Text(mic.filtroDeEco && mic.situacao.semFiltro
                     ? String(localized: "Stopped: on the Mac, allow system audio recording.")
                     : String(localized: "To talk over your Mac, speak close to the watch."))
                    .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if mic.ligado { Button("Turn off", role: .destructive) { mic.desligar(porMim: true) } }
            }
        }
    }
}
