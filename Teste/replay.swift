import Foundation
// Repassa pelo filtro os volumes anotados em ligações de verdade (hora, relógio, Mac, passou).
// Uso: replay pasta-dos-csv
struct Caso { let nome: String, arquivo: String, antiga: Float, eco: [(Double, Double)], voz: [(Double, Double)], minimo: Double }
let casos = [
    Caso(nome: "ligação 1, do zero", arquivo: "eco-real.csv", antiga: 0, eco: [(11.5, 19.9), (28, 41), (49, 53.4)], voz: [(20.3, 23)], minimo: 2.4),
    // Como quando o receptor reinicia com uma medida velha e baixa: às 20:20:41 passou "Conexões".
    Caso(nome: "ligação 2, medida antiga", arquivo: "eco-real-2.csv", antiga: 0.15, eco: [(0, 13.5), (19, 38)], voz: [(14.6, 18)], minimo: 2.8),
    // Interrompendo várias vezes: a voz entrava na conta do eco, e na segunda vez ficou 2,6 s cortada.
    Caso(nome: "ligação 3, atropelando", arquivo: "eco-real-3.csv", antiga: -1, eco: [(15.4, 16.4), (24, 26), (27, 28), (33.4, 35.3), (39.9, 50.6), (61.4, 72.5), (83, 84.6)], voz: [(17, 18.8), (36.2, 39.3), (51.3, 53.4)], minimo: 6.5),
    // Duas palavras curtas ("Abriu?"): o filtro ficava aberto e entrava o que o Mac falava logo depois.
    Caso(nome: "ligação 4, palavra curta", arquivo: "eco-real-4.csv", antiga: -1, eco: [(4.8, 10.8), (30.7, 31.8), (32.7, 33.9), (34.7, 36.9)], voz: [(32, 32.35), (34, 34.3)], minimo: 0.5),
]
/// O que o filtro tinha aprendido na sala, com a TV no volume 25.
let sala: [Float] = [0.31, 0.257, 0.146, 0.08, 0.156, 0.277, 0.209, 0.131, 0.17, 0.119, 0.103, 0.166, 0.128, 0.238, 0.246, 0.354, 0.259, 0.385, 0.273, 0.18, 0.22, 0.302, 0.24, 0.244]
var falhou = false
for c in casos {
    let linhas = try! String(contentsOfFile: CommandLine.arguments[1] + "/" + c.arquivo, encoding: .utf8).split(separator: "\n").map { $0.split(separator: ",").compactMap { Double($0) } }.filter { $0.count == 4 }
    let k0 = linhas[0][0], filtro = FiltroEco(razoes: c.antiga < 0 ? sala : c.antiga > 0 ? [Float](repeating: c.antiga, count: 24) : [])
    var abertos: [Double] = []
    func hora(_ k: Double) -> Double { (k - k0) * 10 + 1_000_000 }
    for b in stride(from: 0, to: linhas.count - 10, by: 10) {
        // Aos poucos, como na vida real: o filtro só lembra os últimos 15 s do que o Mac tocou.
        for l in linhas[b..<min(b + 16, linhas.count)] { filtro.tocou(Float(l[2]), em: hora(l[0]) + 1) }
        var voz: [Float] = []
        for l in linhas[b..<b + 10] { voz += [Float](repeating: Float(l[1]), count: 160) }
        let tudo = filtro.filtrar(voz, fimEm: hora(linhas[b + 9][0]) + 10.5), s = Array(tudo.suffix(1600))
        // O começo da fala, segurado num bloco anterior, também chega.
        for q in 0..<(tudo.count - 1600) / 160 { abertos.append((linhas[b][0] - k0) / 100 - Double((tudo.count - 1600) / 160 - q) / 100) }
        for q in 0..<10 where linhas[b + q][1] > 0.004 && s[q * 160 + 80] >= Float(linhas[b + q][1]) * 0.99 { abertos.append((linhas[b + q][0] - k0) / 100) }
    }
    func soma(_ a: (Double, Double)) -> Double { Double(abertos.filter { $0 >= a.0 && $0 < a.1 }.count) / 100 }
    let primeiras = c.voz.map { v in abertos.first { $0 >= v.0 - 0.1 && $0 < v.1 }.map { String(format: "%.2f", max(0, $0 - v.0)) } ?? "nunca" }
    // Som fora das falas do Mac passa de propósito: só conta como vazamento o que abre com ele tocando.
    let tocando = Set(linhas.indices.filter { i in linhas[max(0, i - 50)...min(i + 5, linhas.count - 1)].contains { $0[2] > 0.02 } }.map { (linhas[$0][0] - k0) / 100 })
    var vazou = 0, seguidos = 0, anterior = -1.0
    for a in abertos where tocando.contains(a) && c.eco.contains(where: { a >= $0.0 && a < $0.1 }) {
        seguidos = a - anterior < 0.015 ? seguidos + 1 : 1
        anterior = a
        // Menos de 100 ms é a borda de quando o Mac começa a falar: uma abertura do filtro dura pelo menos 900.
        if seguidos == 10 { vazou += 10 } else if seguidos > 10 { vazou += 1 }
    }
    let passou = c.voz.map(soma).reduce(0, +)
    print(String(format: "%@: eco vazou %.2f s, voz passou %.2f de %.1f s (mínimo %.1f), começou com atraso de %@ s", c.nome, Double(vazou) / 100, passou, c.voz.reduce(0) { $0 + $1.1 - $1.0 }, c.minimo, primeiras.joined(separator: " e ")))
    if vazou > 0 || passou < c.minimo { falhou = true }
}
// Receptor reiniciado no meio de uma fala do Mac: em 29/12 passou 1,6 s dela, "o computador falando com ele".
do {
    let f = FiltroEco(razoes: sala), eco = [Float](repeating: 0.08, count: 1600)
    f.comecarCego(em: 1_000_000)
    var passou = 0
    for b in 0..<30 {
        let fim = 999_000 + Double(b + 1) * 100
        if fim > 1_001_000 { for q in 0..<16 { f.tocou(0.4, em: fim - 100 + Double(q) * 10) } }
        passou += f.filtrar(eco, fimEm: fim).filter { $0 != 0 }.count
    }
    let calado = FiltroEco(razoes: sala)
    calado.comecarCego(em: 1_000_000)
    let volta = calado.filtrar(eco, fimEm: 1_002_700).filter { $0 != 0 }.count
    print("reinício no meio: passaram \(passou / 16) ms do Mac; com o Mac calado, a voz volta depois de 2,5 s: \(volta == 1600 ? "sim" : "NÃO")")
    if passou > 0 || volta != 1600 { falhou = true }
}
exit(falhou ? 1 : 0)
