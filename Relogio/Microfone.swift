import AVFoundation
import WatchKit

final class Microfone: ObservableObject {
    static let unico = Microfone()

    @Published var ligado = false
    @Published var nivel: Float = 0
    @Published var situacao = Envio.Situacao()
    @Published var aviso = ""

    private var motor = AVAudioEngine()
    private var envio: Envio?
    private var observadores: [NSObjectProtocol] = []

    /// Sem uso por este tempo, desliga: a espera só existe para responder na hora, e gasta bateria.
    /// Depois disso é o Mac que abre o app de novo. Vale também longe de casa, sem Mac por perto.
    private static let esperaMaxima = 300.0
    private var ociosoDesde = Date()
    private var vigia: Timer?
    private var renovacao: Timer?
    private var tomada: Timer?
    private var carregando = false
    private var estado = "ativo"

    private func vigiarOcio() {
        ociosoDesde = Date()
        vigia?.invalidate()
        vigia = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            guard let self else { return }
            // Carregando não desliga: fora do pulso o relógio se bloqueia, e bloqueado o Mac não consegue abrir o app de novo.
            if self.situacao.emUso || self.carregando { self.ociosoDesde = Date() }
            // Com o app na tela não desliga: a volta depende de ele aparecer de novo.
            guard self.estado != "ativo", Date().timeIntervalSince(self.ociosoDesde) > Self.esperaMaxima else { return }
            self.envio?.anotar("5 min sem uso, desliguei o microfone")
            self.desligar()
        }
    }

    @Published var filtroDeEco = Envio.filtroDeEco {
        didSet {
            Envio.filtroDeEco = filtroDeEco
            envio?.anotar(filtroDeEco ? "pediu filtro de eco" : "tirou filtro de eco")
        }
    }

    /// Desligado: liga. Com o Mac ouvindo: mudo ou volta a falar.
    func tocar() {
        if !ligado { ligar() } else { envio?.calar(!situacao.mudo) }
    }

    func mudouEstado(_ estado: String) {
        self.estado = estado
        envio?.estadoDoApp = estado
        envio?.anotar("app \(estado)")
    }

    /// "Desligar" vale até a pessoa ligar de novo; sem isso, voltar para a tela religaria sozinho.
    private var desligadoPorMim = false

    /// App na frente, aberto pela pessoa ou pelo Mac: já entra em espera.
    func apareceu() {
        if !desligadoPorMim { ligar() }
    }

    func ligar() {
        guard !ligado else { return }
        desligadoPorMim = false
        aviso = ""
        AVAudioApplication.requestRecordPermission { liberado in
            DispatchQueue.main.async {
                guard liberado else {
                    self.aviso = String(localized: "Allow the microphone in Settings, Privacy.")
                    return
                }
                self.comecar()
            }
        }
    }

    private func comecar() {
        guard !ligado else { return }
        WKInterfaceDevice.current().isBatteryMonitoringEnabled = true
        let envio = Envio()
        envio.aoMudar = { [weak self] s in
            self?.situacao = s
            self?.envio?.bateria = Int(WKInterfaceDevice.current().batteryLevel * 100)
        }
        envio.estadoDoApp = estado
        self.envio = envio
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default)
            try s.setActive(true)
            try capturar()
            transmitir()
            ligado = true
            vigiarOcio()
            observar()
        } catch {
            aviso = String(localized: "Did not turn on: \(error.localizedDescription)")
            self.envio = nil
        }
    }

    /// Avisa o watchOS que o app está em transmissão: sem isso ele nega o Wi-Fi direto. E precisa repetir: medido no
    /// watchOS 27.4, a conexão direta cai aos 35 s com o microfone ainda ligado.
    private func transmitir() {
        renovacao?.invalidate()
        tomada?.invalidate()
        carregando = false
        olharTomada()
        // O watchOS não avisa quando o relógio sai do carregador.
        tomada = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.olharTomada() }
        renovacao = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.renovar() }
    }

    private func olharTomada() {
        let agora = [.charging, .full].contains(WKInterfaceDevice.current().batteryState)
        guard agora != carregando else { return }
        carregando = agora
        renovar()
        envio?.carregador(agora)
    }

    private func renovar() {
        guard carregando else { return }
        AVAudioSession.sharedInstance().activate(options: []) { [weak envio] ok, erro in
            if !ok { envio?.anotar("transmissão negada: \(erro?.localizedDescription ?? "sem motivo")") }
        }
    }

    private func capturar() throws {
        motor = AVAudioEngine()
        let entrada = motor.inputNode
        let origem = entrada.outputFormat(forBus: 0)
        guard origem.sampleRate > 0, origem.channelCount > 0,
              let destino = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(Envio.taxa),
                                          channels: 1, interleaved: true),
              let conversor = AVAudioConverter(from: origem, to: destino)
        else { throw NSError(domain: "Microfone", code: 1) }
        envio?.anotar("captura \(Int(origem.sampleRate)) Hz")

        entrada.installTap(onBus: 0, bufferSize: AVAudioFrameCount(origem.sampleRate / 10), format: origem) { [weak self] pedaco, _ in
            let cabe = AVAudioFrameCount(Double(pedaco.frameLength) * destino.sampleRate / origem.sampleRate) + 64
            guard let saida = AVAudioPCMBuffer(pcmFormat: destino, frameCapacity: cabe) else { return }
            var entregue = false
            conversor.convert(to: saida, error: nil) { _, estado in
                estado.pointee = entregue ? .noDataNow : .haveData
                defer { entregue = true }
                return entregue ? nil : pedaco
            }
            guard let dados = saida.int16ChannelData, saida.frameLength > 0 else { return }
            let n = Int(saida.frameLength)
            var pico: Int32 = 0
            for i in 0..<n { pico = max(pico, abs(Int32(dados[0][i]))) }
            self?.envio?.receber(Data(bytes: dados[0], count: n * 2))
            guard self?.envio?.estadoDoApp == "ativo" else { return }
            DispatchQueue.main.async { self?.nivel = Float(pico) / 32768 }
        }
        motor.prepare()
        try motor.start()
    }

    private func observar() {
        let c = NotificationCenter.default
        observadores = [
            c.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                let tipo = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                let comecou = tipo == AVAudioSession.InterruptionType.began.rawValue
                self?.envio?.anotar(comecou ? "interrompido" : "interrupção acabou")
                if !comecou { self?.retomar() }
            },
            c.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] n in
                guard let self, (n.object as? AVAudioEngine) === self.motor else { return }
                self.envio?.anotar("áudio reconfigurado")
                self.retomar()
            },
        ]
    }

    private func retomar() {
        guard ligado else { return }
        motor.inputNode.removeTap(onBus: 0)
        motor.stop()
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try capturar()
        } catch {
            envio?.anotar("não retomou: \(error.localizedDescription)")
            aviso = String(localized: "Audio stopped. Tap to turn it on again.")
            desligar()
        }
    }

    func desligar(porMim: Bool = false) {
        desligadoPorMim = porMim
        if porMim { envio?.anotar("desligado no relógio") }
        vigia?.invalidate()
        renovacao?.invalidate()
        tomada?.invalidate()
        observadores.forEach(NotificationCenter.default.removeObserver)
        observadores = []
        motor.inputNode.removeTap(onBus: 0)
        motor.stop()
        envio?.anotar("fim")
        ligado = false
        nivel = 0
        // Espera o resto da fila sair antes de soltar a sessão de áudio.
        let antigo = envio
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            antigo?.encerrar()
            guard !self.ligado else { return }
            self.envio = nil
            try? AVAudioSession.sharedInstance().setActive(false)
        }
    }
}
