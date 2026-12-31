import AppKit
import AVFoundation
import CoreAudio
import CryptoKit
import Foundation
import Network

setvbuf(stdout, nil, _IOLBF, 0)
let taxa = 16_000.0
func diz(_ s: String) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    print("\(f.string(from: Date())) \(s)")
}

/// Põe os blocos em ordem, segura uma folga contra o vaivém do Wi-Fi e entrega ao driver.
final class Tocador {
    private let trava = NSLock()
    private var fila: [Float] = []
    private var guardados: [Int: (voz: [Float], fimEm: Double?)] = [:]
    private var guardadoDesde: Date?
    private var proximo = -1
    private var sessao = ""
    private var tocando = false
    private var alvo = 0.25
    private(set) var secou = 0
    private(set) var cortado = 0.0
    private(set) var enxuto = 0.0
    private var motor: AVAudioEngine?
    private var ultima = Date.distantPast
    private var tentativa = Date.distantPast
    private var ultimoPuxao = Date.distantPast

    /// Programa abriu o microfone: deixa a saída pronta antes de a voz chegar.
    func acordar() {
        trava.lock()
        ultima = Date()
        trava.unlock()
        if motor == nil { ligar() }
    }

    /// `depoisDe`: fim do bloco que o relógio mandou antes deste. Na volta da pausa os números pulam de propósito.
    /// `fimEm`: hora (ms) da última amostra, para o filtro de eco.
    func receber(sessao s: String, inicio: Int, depoisDe: Int, pcm: Data, fimEm: Double?) {
        let voz: [Float] = pcm.withUnsafeBytes { b in b.bindMemory(to: Int16.self).map { Float(Int16(littleEndian: $0)) / 32768 } }
        trava.lock()
        ultima = Date()
        if s != sessao {
            sessao = s
            proximo = inicio
            guardados = [:]
            fila = []
            tocando = false
        }
        if depoisDe == proximo, inicio > proximo { proximo = inicio }
        if inicio >= proximo { guardados[inicio] = (voz, fimEm) }
        encaixar()
        if guardados.isEmpty { guardadoDesde = nil } else if guardadoDesde == nil { guardadoDesde = Date() }
        // Bloco que não veio em 0,4 s não vem mais a tempo: segue do próximo.
        if let d = guardadoDesde, Date().timeIntervalSince(d) > 0.4, let menor = guardados.keys.min() {
            proximo = menor
            encaixar()
            guardadoDesde = guardados.isEmpty ? nil : Date()
        }
        enxugar()
        let semPuxar = Date().timeIntervalSince(ultimoPuxao)
        trava.unlock()
        // O macOS às vezes para a saída sozinho quando o microfone fecha e reabre em seguida: o motor existe, mas ninguém
        // puxa a voz. Em 29/12 a ligação ficou 44 s sem ouvir nada.
        if let m = motor, semPuxar > 0.7 {
            m.stop()
            motor = nil
            tentativa = .distantPast
            diz("a saída tinha parado, religando")
        }
        if motor == nil, Date().timeIntervalSince(tentativa) > 5 {
            tentativa = Date()
            ligar()
        }
    }

    /// Atrasou? Recupera tirando só silêncio, para não comer palavra. Corte seco, só acima de 3,5 s.
    private func enxugar() {
        var sobra = fila.count - Int((alvo + 0.15) * taxa)
        guard sobra > 1600 else { return }
        let q = 160
        var nova: [Float] = []
        nova.reserveCapacity(fila.count)
        var i = 0
        while i < fila.count {
            let fim = min(i + q, fila.count)
            let pedaco = fila[i..<fim]
            if sobra > 0, pedaco.allSatisfy({ abs($0) < 0.02 }) { sobra -= q; enxuto += 0.01 } else { nova += pedaco }
            i = fim
        }
        fila = nova
        let excesso = Double(fila.count) / taxa - 3.5
        if excesso > 0 {
            fila.removeFirst(Int(excesso * taxa))
            cortado += excesso
        }
    }

    private func encaixar() {
        while let (v, fimEm) = guardados.removeValue(forKey: proximo) {
            // Já em ordem: o filtro devolve o começo de uma fala, que pode ter vindo no bloco anterior.
            var voz = v
            if somDoMac.ligado, let fimEm { voz = filtro.filtrar(v, fimEm: fimEm) }
            // A voz do pulso chega baixa: ganho com teto suave, para não estourar perto do microfone.
            fila += filtroPedido ? volume.subir(voz) : voz.map { tanh($0 * 4) }
            proximo += v.count
        }
    }

    private func puxar(_ n: Int, _ saida: UnsafeMutablePointer<Float>) {
        trava.lock()
        defer { trava.unlock() }
        ultimoPuxao = Date()
        if !tocando, Double(fila.count) >= alvo * taxa { tocando = true }
        let k = tocando ? min(n, fila.count) : 0
        for i in 0..<k { saida[i] = fila[i] }
        for i in k..<max(n, k) { saida[i] = 0 }
        fila.removeFirst(k)
        if tocando, k < n {
            tocando = false
            secou += 1
            alvo = min(alvo + 0.05, 0.6)
        }
    }

    private func ligar() {
        guard let aparelho = Self.achar("MicRelogio:feed") else {
            diz("driver não instalado: recebo a voz, mas não tenho onde tocar")
            return
        }
        let m = AVAudioEngine()
        var id = aparelho
        guard let u = m.outputNode.audioUnit,
              AudioUnitSetProperty(u, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, &id,
                                   UInt32(MemoryLayout<AudioDeviceID>.size)) == noErr,
              let f = AVAudioFormat(standardFormatWithSampleRate: taxa, channels: 1)
        else { return diz("não consegui usar o driver") }
        let fonte = AVAudioSourceNode(format: f) { [weak self] _, _, n, lista in
            let b = UnsafeMutableAudioBufferListPointer(lista)
            if let p = b[0].mData?.assumingMemoryBound(to: Float.self) { self?.puxar(Int(n), p) }
            return noErr
        }
        m.attach(fonte)
        m.connect(fonte, to: m.mainMixerNode, format: f)
        do {
            try m.start()
            trava.lock()
            ultimoPuxao = Date()
            trava.unlock()
            motor = m
            diz("tocando no microfone Apple Watch")
        } catch { diz("não toquei: \(error.localizedDescription)") }
    }

    /// Sem voz há 5 s, solta o áudio: ligado à toa ele impede o Mac de dormir.
    func descansar() {
        trava.lock()
        let parado = Date().timeIntervalSince(ultima) > 5
        trava.unlock()
        guard parado, let m = motor else { return }
        m.stop()
        motor = nil
        diz("relógio parou, microfone em silêncio")
    }

    static func achar(_ uid: String) -> AudioDeviceID? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var u = uid as CFString
        var id = AudioDeviceID(0)
        var n = UInt32(MemoryLayout<AudioDeviceID>.size)
        let e = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a,
                                           UInt32(MemoryLayout<CFString>.size), &u, &n, &id)
        return e == noErr && id != 0 ? id : nil
    }
}

let chave = SymmetricKey(data: Data(base64Encoded: Config.chave)!)
let tocador = Tocador()
let fila = DispatchQueue(label: "receptor")
var atrasos: [Double] = []
var ultimoEstado = ""

/// Só com `defaults write <id do receptor> diagnostico -bool true`: por que cada bloco atrasou. Não guarda voz.
/// "tudo parado" é o rádio que sumiu; "só este" é um pacote preso enquanto os outros passavam.
let diagnostico = UserDefaults.standard.bool(forKey: "diagnostico")
var chegouAntes = 0.0
func diagnosticar(inicio: Int, bytes: Int, t: Double, de c: NWConnection) {
    let agora = Date().timeIntervalSince1970 * 1000
    defer { chegouAntes = agora }
    guard diagnostico, agora - t > 400 else { return }
    let vao = agora - chegouAntes
    diz("DIAG atraso \(Int(agora - t)) ms | vão desde o último \(Int(vao)) ms | \(vao > (agora - t) * 0.6 ? "tudo parado" : "só este") | bloco \(bytes / 32) ms | \(c.endpoint)")
}

/// Algum programa do Mac está com o microfone Apple Watch aberto? O relógio espera a resposta mudar.
var usando = false
var abriuEm = Date.distantPast
var faltaPrimeiraVoz = false
/// "1 <ms desde que abriram>" ou "0": com o tempo, o relógio manda também a voz que veio antes de ele saber.
/// No fim, se o filtro de eco foi pedido e não está funcionando: o relógio não pode dizer que está.
func respostaDeUso() -> String {
    (usando ? "1 \(Int(Date().timeIntervalSince(abriuEm) * 1000))" : "0 0") + (filtroPedido && !problemaDoFiltro.isEmpty ? " semfiltro" : "")
}

// Filtro de eco: opção ligada no relógio. Desligada, a voz passa como sempre passou.
let filtro = FiltroEco(razoes: (UserDefaults.standard.array(forKey: "eco") as? [Double] ?? []).map(Float.init))
let somDoMac = SomDoMac()
let nasceu = Date()
var filtroPedido = false
var volume = Volume()
var problemaDoFiltro = "" { didSet { if oldValue.isEmpty != problemaDoFiltro.isEmpty { avisarDoFiltro = true } } }
var avisarDoFiltro = false
var pedindoPermissao = false

/// Última vez em que alguém usava o microfone. Ligar e desligar a escuta do som do Mac mexe no áudio de quem está gravando:
/// o OsmoDive soltava o microfone, a escuta desligava, ele reabria, e em 30/12 isso virou um laço de 2 em 2 segundos.
var ultimoUso = Date.distantPast
let folgaDoFiltro = 300.0

/// Só ouve o som do Mac com a opção ligada e o microfone em uso, ou usado há pouco.
func ajustarFiltro() {
    if usando { ultimoUso = Date() }
    guard filtroPedido else {
        problemaDoFiltro = ""
        if somDoMac.ligado { pararFiltro() }
        return
    }
    guard SomDoMac.liberado else {
        if somDoMac.ligado { pararFiltro() }
        if problemaDoFiltro.isEmpty { diz("filtro de eco: falta a permissão de ouvir o som do Mac") }
        problemaDoFiltro = "permissão"
        guard !pedindoPermissao else { return }
        pedindoPermissao = true
        SomDoMac.pedir { ok in fila.async { diz("filtro de eco: permissão \(ok ? "dada" : "negada")"); ajustarFiltro() } }
        return
    }
    if problemaDoFiltro == "permissão" { problemaDoFiltro = "" }
    filtro.anotarNiveis = UserDefaults.standard.bool(forKey: "ecoNiveis")
    if usando, !somDoMac.ligado {
        if Date().timeIntervalSince(nasceu) < 10 { filtro.comecarCego(em: Date().timeIntervalSince1970 * 1000) }
        let novo = somDoMac.ligar { filtro.tocou($0, em: $1) } ?? ""
        if novo != problemaDoFiltro || novo.isEmpty { diz("filtro de eco: \(novo.isEmpty ? "ligado" : novo)") }
        problemaDoFiltro = novo
    } else if !usando, somDoMac.ligado, Date().timeIntervalSince(ultimoUso) > folgaDoFiltro { pararFiltro() }
}

func guardarNiveis() {
    let novos = Data(filtro.tirarNiveis().utf8)
    let arquivo = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/MicRelogio-eco.csv")
    if let f = try? FileHandle(forWritingTo: arquivo) { f.seekToEndOfFile(); f.write(novos); try? f.close() } else { try? novos.write(to: arquivo) }
}

func pararFiltro() {
    somDoMac.desligar()
    UserDefaults.standard.set(filtro.aprendido.map(Double.init), forKey: "eco")
    diz("filtro de eco: desligado | \(filtro.resumo)")
}
var esperando: [(conexao: NWConnection, atual: Bool, ate: Date)] = []
var vigiado = AudioDeviceID(0)
var enderecoUso = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                             mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)

func conferirUso() {
    let id = Tocador.achar("MicRelogio:mic") ?? 0
    if id != vigiado {
        vigiado = id
        if id != 0 { AudioObjectAddPropertyListenerBlock(id, &enderecoUso, fila) { _, _ in conferirUso() } }
    }
    var v = UInt32(0)
    var n = UInt32(4)
    let agora = id != 0 && AudioObjectGetPropertyData(id, &enderecoUso, 0, nil, &n, &v) == noErr && v != 0
    if agora != usando {
        usando = agora
        if agora {
            abriuEm = Date()
            faltaPrimeiraVoz = true
            tocador.acordar()
        }
        ajustarFiltro()
        diz(agora ? "abriram o microfone: \(quemUsa().joined(separator: ", "))" : "ninguém usa o microfone")
        // Espera 0,7 s: há programa que só espia o microfone, e isso não pode acender o relógio.
        if agora { fila.asyncAfter(deadline: .now() + 0.7) {
            guard usando, Date().timeIntervalSince(ultimoContato) > 3 else { return }
            abridor.abrir()
        } }
    }
    esperando.removeAll { e in
        guard e.atual != usando || e.ate < Date() || avisarDoFiltro else { return false }
        responder(e.conexao, 200, respostaDeUso())
        return true
    }
    avisarDoFiltro = false
}

func ler<T>(_ o: AudioObjectID, _ s: AudioObjectPropertySelector, _ zero: T, _ escopo: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> [T] {
    var a = AudioObjectPropertyAddress(mSelector: s, mScope: escopo, mElement: 0)
    var n = UInt32(0)
    guard AudioObjectGetPropertyDataSize(o, &a, 0, nil, &n) == noErr, n > 0 else { return [] }
    var r = [T](repeating: zero, count: Int(n) / MemoryLayout<T>.stride)
    return AudioObjectGetPropertyData(o, &a, 0, nil, &n, &r) == noErr ? r : []
}

/// Quais programas estão com o microfone Apple Watch aberto agora.
func quemUsa() -> [String] {
    ler(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyProcessObjectList, AudioObjectID(0)).filter {
        ler($0, kAudioProcessPropertyIsRunningInput, UInt32(0)).first == 1
            && ler($0, kAudioProcessPropertyDevices, AudioObjectID(0), kAudioObjectPropertyScopeInput).contains(vigiado)
    }.compactMap { p in
        guard let pid = ler(p, kAudioProcessPropertyPID, pid_t(0)).first else { return nil }
        if let nome = NSRunningApplication(processIdentifier: pid)?.localizedName { return nome }
        var b = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &b, 4096) > 0 else { return "pid \(pid)" }
        let caminho = String(cString: b)
        // O executável do Claude Code se chama pelo número da versão.
        return caminho.contains("/claude/versions/") ? "Claude Code" : URL(fileURLWithPath: caminho).lastPathComponent
    }
}

var ultimoContato = Date.distantPast
var relogioPresente = false
/// O botão "Desligar" do relógio vale até a pessoa abrir o app de novo: o Mac não passa por cima.
var desligadoNoRelogio = false

/// Abre o app no relógio quando ele está fechado e um programa quer o microfone.
/// Usa o canal de desenvolvedor (devicectl): o watchOS não deixa um app fechado ligar o microfone,
/// mas deixa o Mac pareado abrir o app na frente, e aberto ele pode. Precisa do relógio desbloqueado, no pulso.
final class Abridor {
    private var ocupado = false

    func abrir(tentativa: Int = 1) {
        guard !ocupado, !desligadoNoRelogio else { return }
        ocupado = true
        let inicio = Date()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["devicectl", "device", "process", "launch", "--timeout", "20", "--device", Config.relogio, Config.app]
        let saida = Pipe()
        p.standardOutput = saida
        p.standardError = saida
        p.terminationHandler = { p in
            let texto = String(decoding: saida.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            fila.async {
                self.ocupado = false
                let levou = String(format: "%.1f s", Date().timeIntervalSince(inicio))
                if p.terminationStatus == 0 { return diz("abri o app no relógio em \(levou)") }
                let travado = texto.contains("Locked")
                if tentativa == 1 { diz(travado ? "relógio travado: abro assim que destravar" : "não abri o app no relógio em \(levou): \(texto.split(separator: "\n").first ?? "")") }
                // Insiste enquanto o programa espera a voz: a pessoa pode estar pondo o relógio no pulso.
                guard tentativa < 20 else { return }
                fila.asyncAfter(deadline: .now() + 2) {
                    guard usando, Date().timeIntervalSince(ultimoContato) > 3 else { return }
                    self.abrir(tentativa: tentativa + 1)
                }
            }
        }
        do { try p.run() } catch { ocupado = false; diz("devicectl não rodou: \(error.localizedDescription)") }
    }
}
let abridor = Abridor()

/// Registra quando o relógio entra ou sai da espera. Todo pedido dele passa por aqui.
func relogioFalou() {
    ultimoContato = Date()
    guard !relogioPresente else { return }
    relogioPresente = true
    desligadoNoRelogio = false
    diz("relógio pronto, em espera")
}

func responder(_ c: NWConnection, _ codigo: Int, _ texto: String) {
    let cabeca = "HTTP/1.1 \(codigo) OK\r\n" + (codigo == 204 ? "" : "Content-Length: \(texto.utf8.count)\r\n") + "\r\n"
    c.send(content: Data((cabeca + texto).utf8), completion: .contentProcessed { _ in })
}

func meusEnderecos() -> [String] {
    var lista: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&lista) == 0 else { return [] }
    defer { freeifaddrs(lista) }
    var r: [String] = []
    for p in sequence(first: lista, next: { $0?.pointee.ifa_next }) {
        guard let i = p?.pointee, let e = i.ifa_addr, e.pointee.sa_family == UInt8(AF_INET),
              String(cString: i.ifa_name).hasPrefix("en") else { continue }
        var h = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        getnameinfo(e, socklen_t(e.pointee.sa_len), &h, socklen_t(h.count), nil, 0, NI_NUMERICHOST)
        let ip = String(cString: h)
        if !ip.hasPrefix("169.254") { r.append(ip) }
    }
    return r
}

/// Pacotes aceitos há pouco. Quem grava a rede não consegue ler a voz, mas poderia mandar o mesmo pacote de novo, e a frase
/// voltaria a sair no microfone, onde pode haver um assistente que mexe no Mac. Pacote repetido ou velho é recusado.
var aceitos: [Data: Double] = [:]
let validade = 15_000.0
func inedito(_ nonce: Data, em t: Double) -> Bool {
    let agora = Date().timeIntervalSince1970 * 1000
    guard abs(agora - t) < validade, aceitos[nonce] == nil else { return false }
    aceitos = aceitos.filter { agora - $0.value < validade * 2 }
    aceitos[nonce] = agora
    return true
}

func atender(_ metodo: String, _ caminho: String, _ corpo: Data, de conexao: NWConnection) -> (Int, String) {
    // O relógio guarda os endereços que voltam aqui, para achar o Mac quando o IP mudar.
    if caminho == "/ping" {
        return (200, ([String(Int(Date().timeIntervalSince1970 * 1000))] + meusEnderecos()).joined(separator: " "))
    }
    if caminho == "/agora" { relogioFalou(); return (200, respostaDeUso()) }
    guard metodo == "POST", caminho == "/audio" else { return (404, "") }
    guard let caixa = try? AES.GCM.SealedBox(combined: corpo), let claro = try? AES.GCM.open(caixa, using: chave),
          claro.count >= 4 else { return (403, "") }
    let n = claro.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
    guard claro.count >= 4 + n,
          let c = try? JSONSerialization.jsonObject(with: claro.subdata(in: 4..<4 + n)) as? [String: Any],
          let s = c["s"] as? String, let i = c["i"] as? Int, let t = c["t"] as? Double else { return (400, "") }
    guard inedito(Data(caixa.nonce), em: t) else { return (403, "") }
    let pcm = claro.subdata(in: 4 + n..<claro.count)
    relogioFalou()
    let pediu = c["eco"] as? Bool ?? false
    if pediu != filtroPedido { filtroPedido = pediu; pedindoPermissao = false; ajustarFiltro() }
    if !pcm.isEmpty {
        tocador.receber(sessao: s, inicio: i, depoisDe: c["de"] as? Int ?? -1, pcm: pcm, fimEm: t)
        if faltaPrimeiraVoz {
            faltaPrimeiraVoz = false
            let comeco = abriuEm.timeIntervalSince1970 - (t / 1000 - Double(pcm.count / 2) / 16000)
            diz(String(format: "primeira voz em %.2f s, a partir de %.2f s antes de abrirem", Date().timeIntervalSince(abriuEm), comeco))
        }
        atrasos.append(Date().timeIntervalSince1970 * 1000 - t)
        diagnosticar(inicio: i, bytes: pcm.count, t: t, de: conexao)
    }
    ultimoEstado = "falhas \(c["falhas"] ?? 0) | app \(c["app"] ?? "") | bateria \(c["bat"] ?? -1)%"
    for e in c["ev"] as? [String] ?? [] {
        diz("[\(s)] \(e)")
        if e == "desligado no relógio" { desligadoNoRelogio = true }
    }
    return (204, "")
}

func ler(_ c: NWConnection, _ resto: Data) {
    var dados = resto
    while let fim = dados.range(of: Data("\r\n\r\n".utf8)) {
        let linhas = String(decoding: dados[dados.startIndex..<fim.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let pedido = linhas[0].split(separator: " ")
        let tam = linhas.dropFirst().first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
        guard pedido.count >= 2, tam >= 0, tam < 1_000_000 else { return c.cancel() }
        guard dados.distance(from: fim.upperBound, to: dados.endIndex) >= tam else { break }
        let corpo = Data(dados[fim.upperBound..<fim.upperBound + tam])
        if pedido[1].hasPrefix("/uso") {
            esperando.append((c, pedido[1].hasSuffix("=1"), Date().addingTimeInterval(20)))
            conferirUso()
        } else {
            let (codigo, texto) = atender(String(pedido[0]), String(pedido[1]), corpo, de: c)
            if codigo >= 400 { diz("recusado: \(codigo) \(pedido[1])") }
            responder(c, codigo, texto)
        }
        dados = Data(dados[(fim.upperBound + tam)...])
    }
    guard dados.count < 1_100_000 else { return c.cancel() }
    c.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { novo, _, acabou, erro in
        if let novo { dados.append(novo) }
        if acabou || erro != nil {
            esperando.removeAll { $0.conexao === c }
            c.cancel()
        } else { ler(c, dados) }
    }
}

let porta = NWEndpoint.Port(rawValue: UInt16(CommandLine.arguments.dropFirst().first ?? "48484")!)!
let tcp = NWProtocolTCP.Options()
tcp.noDelay = true
let rede = NWParameters(tls: nil, tcp: tcp)
rede.allowLocalEndpointReuse = true
let ouvinte = try NWListener(using: rede, on: porta)
ouvinte.newConnectionHandler = { c in
    c.start(queue: fila)
    if diagnostico { diz("DIAG conexão de \(c.endpoint)") }
    ler(c, Data())
}
ouvinte.stateUpdateHandler = { e in
    if case .ready = e { diz("esperando o relógio na porta \(porta)") }
    if case .failed(let erro) = e { diz("porta ocupada: \(erro)"); exit(1) }
}
ouvinte.start(queue: fila)

let ritmo = DispatchSource.makeTimerSource(queue: fila)
ritmo.schedule(deadline: .now() + 1, repeating: 1)
var voltas = 0
ritmo.setEventHandler {
    tocador.descansar()
    conferirUso()
    ajustarFiltro()
    voltas += 1
    if relogioPresente, Date().timeIntervalSince(ultimoContato) > 6 {
        relogioPresente = false
        diz("relógio sumiu")
    }
    if filtro.anotarNiveis, voltas % 3 == 0 { guardarNiveis() }
    // Guarda no caminho: reiniciar o receptor não pode fazer o filtro começar do zero.
    if voltas % 15 == 0, somDoMac.ligado, filtro.aprendido.count >= 8 { UserDefaults.standard.set(filtro.aprendido.map(Double.init), forKey: "eco") }
    guard voltas % 15 == 0, !atrasos.isEmpty else { return }
    let o = atrasos.sorted()
    diz("atraso ms p50 \(Int(o[o.count / 2])) p95 \(Int(o[Int(Double(o.count - 1) * 0.95)])) máx \(Int(o.last!)) | secou \(tocador.secou)x | cortado \(String(format: "%.1f", tocador.cortado))s | silêncio tirado \(String(format: "%.1f", tocador.enxuto))s | \(ultimoEstado)\(somDoMac.ligado ? " | \(filtro.resumo)" : "")")
    atrasos = []
}
ritmo.resume()
dispatchMain()
