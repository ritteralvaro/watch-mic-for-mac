import Foundation
import Network

/// HTTP curto em conexão própria, presa ao Wi-Fi do relógio. Com o iPhone por perto, o URLSession manda tudo por Bluetooth
/// até ele, e é ele quem fala com o Mac. O watchOS só libera este caminho com a sessão de áudio ativa (TN3135).
/// Tudo roda na fila de quem chama.
final class Direto {
    private let fila: DispatchQueue
    private var livres: [NWConnection] = []
    private var presos: [UUID: (String) -> Void] = [:]
    private var destino = ""
    private let rede: NWInterface.InterfaceType?

    init(fila: DispatchQueue, rede: NWInterface.InterfaceType? = .wifi) { self.fila = fila; self.rede = rede }

    func fechar() {
        livres.forEach { $0.stateUpdateHandler = nil; $0.cancel() }
        livres = []
        // Quem ainda espera resposta desiste já: preso numa conexão morta, falharia segundos depois e derrubaria a nova.
        let soltar = presos.values
        presos = [:]
        soltar.forEach { $0("fechado") }
    }

    private func nova(_ host: String, _ porta: NWEndpoint.Port) -> NWConnection {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let p = NWParameters(tls: nil, tcp: tcp)
        if let rede { p.requiredInterfaceType = rede }
        p.preferNoProxies = true
        let c = NWConnection(host: NWEndpoint.Host(host), port: porta, using: p)
        c.start(queue: fila)
        return c
    }

    func pedir(_ url: URL, corpo: Data?, prazo: Double, _ fim: @escaping (Data?, Int, String?) -> Void) {
        guard let host = url.host, let n = url.port, let porta = NWEndpoint.Port(rawValue: UInt16(n)) else { return fim(nil, 0, "endereço") }
        if destino != host { fechar(); destino = host }
        let c = livres.popLast() ?? nova(host, porta)
        let numero = UUID()
        var acabou = false
        var espera = ""
        func terminar(_ dados: Data?, _ codigo: Int, _ erro: String?) {
            guard !acabou else { return }
            acabou = true
            self.presos[numero] = nil
            c.stateUpdateHandler = nil
            if erro == nil, destino == host {
                c.stateUpdateHandler = { [weak self, weak c] e in
                    if case .failed = e, let c { self?.livres.removeAll { $0 === c }; c.cancel() }
                }
                livres.append(c)
            } else { c.cancel() }
            fim(dados, codigo, erro)
        }
        presos[numero] = { terminar(nil, 0, $0) }
        c.stateUpdateHandler = { e in
            // Em espera pode ser só o Wi-Fi acordando: guarda o motivo e deixa o prazo decidir.
            if case .waiting(let motivo) = e { espera = "\(motivo)" }
            if case .failed(let motivo) = e { terminar(nil, 0, "\(motivo)") }
        }
        fila.asyncAfter(deadline: .now() + prazo) { terminar(nil, 0, "prazo \(espera)") }

        let caminho = url.path + (url.query.map { "?\($0)" } ?? "")
        var pedido = Data("\(corpo == nil ? "GET" : "POST") \(caminho) HTTP/1.1\r\nHost: \(host)\r\nContent-Length: \(corpo?.count ?? 0)\r\n\r\n".utf8)
        if let corpo { pedido.append(corpo) }
        c.send(content: pedido, completion: .contentProcessed { e in if let e { terminar(nil, 0, "\(e)") } })

        func ler(_ ja: Data) {
            c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { novo, _, fechou, erro in
                guard !acabou else { return }
                let dados = ja + (novo ?? Data())
                if let r = Self.resposta(dados) { return terminar(r.corpo, r.codigo, nil) }
                guard erro == nil, !fechou, dados.count < 65_536 else { return terminar(nil, 0, erro.map { "\($0)" } ?? "fechou") }
                ler(dados)
            }
        }
        ler(Data())
    }

    /// Nulo enquanto a resposta não chegou inteira.
    static func resposta(_ dados: Data) -> (codigo: Int, corpo: Data)? {
        guard let fim = dados.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let linhas = String(decoding: dados[dados.startIndex..<fim.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let partes = linhas[0].split(separator: " ")
        guard partes.count >= 2, let codigo = Int(partes[1]) else { return (0, Data()) }
        let tam = linhas.dropFirst().first { $0.lowercased().hasPrefix("content-length:") }
            .flatMap { Int($0.split(separator: ":")[1].trimmingCharacters(in: .whitespaces)) } ?? 0
        guard dados.distance(from: fim.upperBound, to: dados.endIndex) >= tam else { return nil }
        return (codigo, Data(dados[fim.upperBound..<dados.index(fim.upperBound, offsetBy: tam)]))
    }
}
