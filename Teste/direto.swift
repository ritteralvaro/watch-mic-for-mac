import Foundation

// Confere o caminho do Wi-Fi direto contra um receptor de teste, sem prender à placa de Wi-Fi. Uso: direto porta
let base = "http://127.0.0.1:\(CommandLine.arguments[1])/"
let fila = DispatchQueue(label: "t")
let direto = Direto(fila: fila, rede: nil)
var falhou = false
func conferir(_ nome: String, _ ok: Bool, _ veio: String) {
    print("\(ok ? "ok    " : "FALHOU") direto, \(nome): \(veio)")
    if !ok { falhou = true }
}
func pedir(_ caminho: String, prazo: Double, depois: (() -> Void)? = nil) -> (codigo: Int, erro: String?, levou: Double, texto: String) {
    let s = DispatchSemaphore(value: 0), t = Date()
    var r = (0, nil as String?, 0.0, "")
    fila.async { direto.pedir(URL(string: base + caminho)!, corpo: nil, prazo: prazo) { d, c, e in r = (c, e, Date().timeIntervalSince(t), String(decoding: d ?? Data(), as: UTF8.self)); s.signal() } }
    depois?()
    s.wait()
    return r
}
for vez in 1...3 { let r = pedir("ping", prazo: 3); conferir("ping \(vez)", r.codigo == 200, "\(r.codigo) \(r.erro ?? "")") }
// Este fica preso no Mac até o uso do microfone mudar. Fechar tem que soltar na hora, para ir pelo outro caminho.
let emUso = pedir("agora", prazo: 3).texto.hasPrefix("1") ? 1 : 0
let preso = pedir("uso?atual=\(emUso)", prazo: 6) { fila.asyncAfter(deadline: .now() + 0.5) { direto.fechar() } }
conferir("pedido preso solta ao fechar", preso.erro != nil && preso.levou < 1.5, String(format: "%.1f s", preso.levou))
let r = pedir("ping", prazo: 3); conferir("volta depois de fechar", r.codigo == 200, "\(r.codigo)")
let partida = Data("HTTP/1.1 200 OK\r\nContent-Length: 4\r\n\r\nab".utf8)
conferir("resposta pela metade espera o resto", Direto.resposta(partida) == nil && Direto.resposta(partida + Data("cd".utf8))?.corpo == Data("abcd".utf8), "")
exit(falhou ? 1 : 0)
