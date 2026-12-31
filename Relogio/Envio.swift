import CryptoKit
import Foundation

/// Manda PCM 16 bits, 16 kHz, mono em POSTs curtos. Começa pelo URLSession, que funciona sempre, e passa para o Wi-Fi
/// direto assim que ele responde. Se o direto falha, volta na hora e tenta de novo depois.
final class Envio {
    static let taxa = 16_000

    struct Situacao {
        var conectado = false
        var transmitindo = false
        var emUso = false
        var mudo = false
        var atrasoMs = 0
        var naFila = 0.0
        var falhas = 0
        var erro = ""
        /// Pedi o filtro de eco e o Mac respondeu que não conseguiu.
        var semFiltro = false
    }

    /// Opção da pessoa: enquanto o Mac toca som, só passa voz perto do relógio. Quem filtra é o Mac.
    static var filtroDeEco: Bool {
        get { UserDefaults.standard.bool(forKey: "filtroDeEco") }
        set { UserDefaults.standard.set(newValue, forKey: "filtroDeEco") }
    }

    private struct Bloco {
        let inicio: Int
        let pcm: Data
        let capturadoEm: Double
    }

    /// Em pausa guarda só no relógio os últimos 3 s; ao retomar, manda a partir de quando o programa abriu o microfone.
    private static let anterior = 3.0
    private var enviadoAte = -1
    private var transmitindo = false
    /// Um programa do Mac está com o microfone aberto.
    private var emUso = false
    private var mudo = false
    private var perguntando = false
    private var batendo = false
    private var encerrado = false

    var aoMudar: ((Situacao) -> Void)?
    var estadoDoApp = "ativo"
    var bateria = -1

    private let fila = DispatchQueue(label: "envio")
    private let sessao: URLSession
    private lazy var direto = Direto(fila: fila)
    private var peloDireto = false
    /// Fora do carregador o Wi-Fi do relógio vai e vem, e cada troca de caminho deixa segundos mudos. Medido no
    /// watchOS 27.4, na bateria: 13 trocas e 5 quedas em 8 min com o relógio no pulso, e uns 10 s de direto em 10 min com
    /// ele parado ao lado do Mac. Por isso o direto só vale carregando.
    private var carregando = false
    private var testando = false
    /// Para comparar os dois caminhos: abrir o app com `-rota antiga`.
    private let soAntiga = UserDefaults.standard.string(forKey: "rota") == "antiga"
    private let chave = SymmetricKey(data: Data(base64Encoded: Config.chave)!)
    private let id = String(UUID().uuidString.prefix(8))
    private var espera: [Bloco] = []
    private var proxima = 0
    private var noAr = 0
    private var base: URL?
    private var diferenca = 0.0
    private var procurando = false
    private var falhasSeguidas = 0
    private var eventos: [String] = []
    private var situacao = Situacao()

    init() {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 5
        c.httpMaximumConnectionsPerHost = 3
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.urlCache = nil
        sessao = URLSession(configuration: c)
        fila.async { self.procurar() }
        bater()
    }

    /// Sem isto o pedido preso no Mac se renova para sempre, e o envio antigo segue vivo ao lado do novo.
    func encerrar() { fila.async { self.encerrado = true; self.peloDireto = false; self.direto.fechar() } }

    /// Um pedido ao Mac pelo caminho que estiver valendo. A resposta volta na fila, com o caminho usado.
    private func pedir(_ url: URL, corpo: Data? = nil, prazo: Double, _ fim: @escaping (Data?, Int, String?, Bool) -> Void) {
        if peloDireto {
            return direto.pedir(url, corpo: corpo, prazo: corpo == nil ? prazo : 1.5) { dados, codigo, erro in
                if let erro { self.largarDireto(erro) }
                fim(dados, codigo, erro, true)
            }
        }
        var pedido = URLRequest(url: url)
        pedido.timeoutInterval = prazo
        if let corpo {
            pedido.httpMethod = "POST"
            pedido.httpBody = corpo
            pedido.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        sessao.dataTask(with: pedido) { dados, resposta, erro in
            let e = (erro as NSError?).map { "\($0.domain) \($0.code)" }
            self.fila.async { fim(dados, (resposta as? HTTPURLResponse)?.statusCode ?? 0, e, false) }
        }.resume()
    }

    /// Troca assim que sai do carregador, antes de o Wi-Fi sumir: esperar a falha custaria 1,5 s de voz.
    func carregador(_ ligado: Bool) {
        fila.async {
            guard self.carregando != ligado else { return }
            self.carregando = ligado
            self.eventos.append(ligado ? "carregando" : "na bateria")
            if ligado { self.testarDireto() } else { self.largarDireto("na bateria") }
        }
    }

    private func largarDireto(_ motivo: String) {
        guard peloDireto else { return }
        peloDireto = false
        direto.fechar()
        eventos.append("rota: pelo iPhone (\(motivo))")
        fila.asyncAfter(deadline: .now() + 5) { self.testarDireto() }
    }

    private func testarDireto(_ vez: Int = 1) {
        guard carregando, !soAntiga, !encerrado, !peloDireto, !testando, let base else { return }
        testando = true
        direto.pedir(base.appendingPathComponent("ping"), corpo: nil, prazo: 4) { _, codigo, erro in
            self.testando = false
            guard !self.encerrado else { return }
            if codigo == 200, self.base == base, self.carregando {
                self.peloDireto = true
                self.eventos.append("rota: Wi-Fi direto")
                self.despachar()
            } else {
                if vez == 1 { self.eventos.append("rota: direto não respondeu (\(erro ?? "HTTP \(codigo)"))") }
                self.fila.asyncAfter(deadline: .now() + (vez < 4 ? 2 : 15)) { self.testarDireto(vez + 1) }
            }
        }
    }

    func receber(_ pcm: Data) {
        let agora = Date().timeIntervalSince1970 * 1000
        fila.async {
            guard !self.mudo else { self.proxima += pcm.count / 2; return }
            self.espera.append(Bloco(inicio: self.proxima, pcm: pcm, capturadoEm: agora))
            self.proxima += pcm.count / 2
            // Ao vivo: voz com mais de 3,5 s de espera já não serve, e segurá-la só atrasa a próxima.
            let limite = Int(Double(Self.taxa * 2) * (self.transmitindo ? 3.5 : Self.anterior))
            var parado = self.espera.reduce(0) { $0 + $1.pcm.count }
            while parado > limite, self.espera.count > 1 { parado -= self.espera.removeFirst().pcm.count }
            self.despachar()
        }
    }

    /// Mudo: nada do que for dito sai do relógio, nem depois. Acaba no toque ou quando o programa fecha o microfone.
    func calar(_ novo: Bool) {
        fila.async {
            guard novo != self.mudo, self.emUso || !novo else { return }
            self.mudo = novo
            self.espera = []
            self.atualizar()
        }
    }

    /// Resposta do Mac: "0", ou "1 <ms desde que abriram o microfone>".
    private func obedecer(_ dados: Data) {
        let partes = String(decoding: dados, as: UTF8.self).split(separator: " ")
        let uso = partes.first == "1"
        situacao.semFiltro = partes.last == "semfiltro"
        if !uso { mudo = false }
        if uso, !emUso {
            let desde = partes.count > 1 ? Double(partes[1]) ?? 0 : 0
            let corte = Date().timeIntervalSince1970 * 1000 - desde - 300
            espera.removeAll { $0.capturadoEm < corte }
        }
        emUso = uso
        atualizar()
    }

    private func atualizar() {
        let novo = emUso && !mudo
        if novo != transmitindo {
            transmitindo = novo
            eventos.append(novo ? "ouvindo" : mudo ? "mudo" : "pausado")
        }
        situacao.transmitindo = transmitindo
        situacao.emUso = emUso
        situacao.mudo = mudo
        publicar()
        despachar()
    }

    /// Pedido que o Mac segura até o uso do microfone mudar: avisa na hora sem ficar perguntando.
    private func perguntar() {
        guard !encerrado, !perguntando, let base,
              let url = URL(string: "uso?atual=\(emUso ? 1 : 0)", relativeTo: base) else { return }
        perguntando = true
        pedir(url, prazo: 30) { dados, codigo, erro, foiDireto in
            self.perguntando = false
            if erro == nil, codigo == 200, let dados {
                self.obedecer(dados)
                self.perguntar()
            } else if foiDireto {
                // Só este caminho caiu: pergunta pelo outro, sem parar a voz.
                self.perguntar()
            } else {
                // Rede caiu: para de mandar, mas o mudo fica. Só o Mac dizendo "0" tira.
                self.emUso = false
                self.atualizar()
                self.procurar()
            }
        }
    }

    /// Na pausa o Wi-Fi do relógio cochila e a resposta presa no Mac chega segundos depois.
    /// Um toque curto por segundo mantém o rádio acordado e já traz o estado do microfone.
    private func bater() {
        fila.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !self.encerrado else { return }
            self.bater()
            guard !self.transmitindo, !self.batendo, let base = self.base else { return }
            self.batendo = true
            self.pedir(base.appendingPathComponent("agora"), prazo: 5) { dados, _, erro, _ in
                self.batendo = false
                if erro == nil, let dados, dados.first == UInt8(ascii: "1") || self.situacao.semFiltro != String(decoding: dados, as: UTF8.self).hasSuffix("semfiltro") { self.obedecer(dados) }
            }
        }
    }

    func anotar(_ evento: String) {
        fila.async {
            self.eventos.append(evento)
            self.despachar()
        }
    }

    private func procurar() {
        guard !encerrado, !procurando else { return }
        procurando = true
        base = nil
        peloDireto = false
        // Todos ao mesmo tempo e fica o primeiro que responder: um endereço morto não segura os outros.
        let guardados = UserDefaults.standard.stringArray(forKey: "enderecos") ?? []
        let todos = Array(Set(guardados + Config.enderecos)).compactMap(URL.init(string:))
        Task {
            let achado = await withTaskGroup(of: (URL, Double)?.self) { grupo -> (URL, Double)? in
                for url in todos { grupo.addTask { await self.medir(url).map { (url, $0) } } }
                for await r in grupo {
                    if let r { grupo.cancelAll(); return r }
                }
                return nil
            }
            guard let (url, d) = achado else {
                self.fila.asyncAfter(deadline: .now() + 1) {
                    self.procurando = false
                    self.situacao.conectado = false
                    self.publicar()
                    self.procurar()
                }
                return
            }
            self.fila.async {
                self.base = url
                self.diferenca = d
                self.procurando = false
                self.falhasSeguidas = 0
                self.situacao.conectado = true
                self.eventos.append("conectou \(url.host ?? "")")
                self.publicar()
                self.despachar()
                self.perguntar()
                self.testarDireto()
            }
        }
    }

    /// Diferença entre o relógio do Mac e o daqui, pela ida e volta mais curta.
    private func medir(_ url: URL) async -> Double? {
        var melhor: (volta: Double, diferenca: Double)?
        for _ in 0..<5 {
            let antes = Date().timeIntervalSince1970 * 1000
            do {
                let (dados, _) = try await sessao.data(from: url.appendingPathComponent("ping"))
                let depois = Date().timeIntervalSince1970 * 1000
                let partes = String(decoding: dados, as: UTF8.self).split(separator: " ").map(String.init)
                guard let mac = partes.first.flatMap(Double.init) else { return nil }
                if partes.count > 1 {
                    UserDefaults.standard.set(partes.dropFirst().map { "http://\($0):48484" }, forKey: "enderecos")
                }
                let volta = depois - antes
                if melhor == nil || volta < melhor!.volta {
                    melhor = (volta, mac - (antes + depois) / 2)
                }
            } catch {
                fila.async {
                    self.situacao.erro = "\((error as NSError).domain) \((error as NSError).code)"
                    self.publicar()
                }
                return nil
            }
        }
        return melhor?.diferenca
    }

    private func despachar() {
        while noAr < 2, let base, (transmitindo && !espera.isEmpty) || !eventos.isEmpty {
            // Junta o que acumulou, até 1 s por POST: rede lenta vira bloco maior, não fila.
            var lote: [Bloco] = []
            var bytes = 0
            while transmitindo, let b = espera.first, bytes < Self.taxa * 2 {
                if let ultimo = lote.last, ultimo.inicio + ultimo.pcm.count / 2 != b.inicio { break }
                lote.append(b)
                bytes += b.pcm.count
                espera.removeFirst()
            }
            let anotados = eventos
            eventos = []
            enviar(lote, anotados, base)
        }
        situacao.naFila = Double(espera.reduce(0) { $0 + $1.pcm.count }) / Double(Self.taxa * 2)
    }

    private func enviar(_ lote: [Bloco], _ anotados: [String], _ base: URL) {
        let cabecalho: [String: Any] = [
            "s": id, "i": lote.first?.inicio ?? -1, "de": enviadoAte,
            "t": (lote.last?.capturadoEm ?? Date().timeIntervalSince1970 * 1000) + diferenca,
            "app": estadoDoApp, "bat": bateria, "ev": anotados, "falhas": situacao.falhas,
            "eco": Self.filtroDeEco,
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: cabecalho) else { return }
        var claro = Data()
        withUnsafeBytes(of: UInt32(json.count).littleEndian) { claro.append(contentsOf: $0) }
        claro.append(json)
        lote.forEach { claro.append($0.pcm) }
        if let ultimo = lote.last { enviadoAte = ultimo.inicio + ultimo.pcm.count / 2 }
        noAr += 1
        mandar(claro, lote.last?.capturadoEm, anotados, base)
    }

    /// Cifra na hora de mandar: o Mac recusa pacote repetido, e o que falhou no Wi-Fi direto vai de novo pelo outro caminho.
    private func mandar(_ claro: Data, _ capturadoEm: Double?, _ anotados: [String], _ base: URL) {
        guard let corpo = try? AES.GCM.seal(claro, using: chave).combined else { noAr -= 1; return }
        pedir(base.appendingPathComponent("audio"), corpo: corpo, prazo: 5) { _, codigo, erro, foiDireto in
            if foiDireto, erro != nil { return self.mandar(claro, capturadoEm, anotados, base) }
            self.noAr -= 1
            if erro == nil, codigo == 204 {
                self.falhasSeguidas = 0
                self.situacao.conectado = true
                if let t = capturadoEm { self.situacao.atrasoMs = Int(Date().timeIntervalSince1970 * 1000 - t) }
            } else {
                self.eventos.insert(contentsOf: anotados, at: 0)
                self.situacao.falhas += 1
                self.falhasSeguidas += 1
                self.situacao.erro = erro ?? "HTTP \(codigo)"
                self.eventos.append("falha: \(self.situacao.erro)")
                if self.falhasSeguidas >= 2 { self.procurar() }
            }
            self.publicar()
            self.despachar()
        }
    }

    private func publicar() {
        let s = situacao
        DispatchQueue.main.async { self.aoMudar?(s) }
    }
}
