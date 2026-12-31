import Foundation

// Prova o filtro sem relógio: eco simulado (atraso, reverberação, ruído) por cima de voz gravada no pulso.
// Uso: teste-eco voz-do-mac.wav voz-do-pulso.wav
func ler(_ arquivo: String) -> [Float] {
    let d = try! Data(contentsOf: URL(fileURLWithPath: arquivo))
    let ini = d.range(of: Data("data".utf8))!.upperBound + 4
    return d.subdata(in: ini..<d.count - (d.count - ini) % 2).withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
}
func db(_ x: Double) -> String { x <= 0 ? "-inf" : String(format: "%.0f", 10 * log10(x)) }
@main struct Prova {
    static func main() {
        let mac = ler(CommandLine.arguments[1]), pulso = ler(CommandLine.arguments[2])
        let n = min(mac.count, 16000 * 60)
        let picoPulso = pulso.map(abs).sorted()[pulso.count * 995 / 1000]
        var falhou = false
        print("eco/voz  atraso  eco que sobrou  voz que passou  abriu à toa")
        for (razao, atraso) in [(0.15, 80), (0.15, 300), (0.3, 180), (0.5, 180), (0.8, 180)] as [(Float, Int)] {
            // Trechos: 0-20 s só o Mac fala; 20-40 s a pessoa interrompe com o Mac falando; 40-60 s o Mac calado.
            var eco = [Float](repeating: 0, count: n)
            let picoMac = mac.map(abs).max()!
            for i in 0..<n {
                for (ms, g) in [(0, 1.0), (23, 0.5), (61, 0.3), (130, 0.15)] as [(Int, Float)] {
                    let j = i - (atraso + ms) * 16
                    if j >= 0, j < 16000 * 40 { eco[i] += mac[j] * g }
                }
                eco[i] = eco[i] / picoMac / 1.5 * picoPulso * razao + Float.random(in: -0.0008...0.0008)
            }
            let f = FiltroEco()
            var sai = [Float](), entra = [Float](), fala = [Float](repeating: 0, count: n)
            for i in 16000 * 20..<n { fala[i] = pulso[(i + 16000 * 30) % pulso.count] }
            for i in 0..<n { entra.append(eco[i] + fala[i]) }
            for b in stride(from: 0, to: n - 1600, by: 1600) {
                for q in stride(from: b, to: b + 1600, by: 160) where q < 16000 * 40 {
                    f.tocou(mac[q..<q + 160].map(abs).max()!, em: 1_000_000 + Double(q) / 16)
                }
                sai += f.filtrar(Array(entra[b..<b + 1600]), fimEm: 1_000_000 + Double(b + 1600) / 16).suffix(1600)
            }
            let e = { (v: [Float], a: Int, z: Int) in v[16000 * a..<min(16000 * z, v.count)].reduce(0.0) { $0 + Double($1 * $1) } }
            let sobra = e(sai, 0, 20) / e(entra, 0, 20)
            var tem = 0, veio = 0, atoa = 0
            for q in stride(from: 16000 * 20, to: 16000 * 40, by: 160) where q + 160 <= sai.count {
                if fala[q..<q + 160].map(abs).max()! > picoPulso * 0.15 { tem += 1; if sai[q + 80] != 0 { veio += 1 } }
            }
            for q in stride(from: 0, to: 16000 * 20, by: 160) where sai[q..<q + 160].contains(where: { $0 != 0 }) { atoa += 1 }
            let livre = zip(sai[16000 * 41..<sai.count], entra[16000 * 41..<sai.count]).allSatisfy { $0 == $1 }
            // Só informa: a voz gravada aqui é quase só murmúrio, longe de quem interrompe. Quem cobra que a voz passe é o replay, com ligação de verdade.
            let pct = 100 * veio / max(tem, 1)
            print(String(format: "%5.2f  %5d ms  %8@ dB  %11d%%  %9.1f s   Mac calado: %@", razao, atraso, db(sobra) as NSString, pct, Double(atoa) / 100, livre ? "intacta" : "ALTERADA"))
            if !livre || (razao <= 0.3 && atoa > 60) { falhou = true }
        }
        // Volume: voz alta não passa de 0,99 e voz baixa sobe as 4 vezes.
        var v = Volume(), alta = [Float](), baixa = [Float]()
        for b in 0..<20 { alta += v.subir((0..<1600).map { 0.6 * sin(Float(b * 1600 + $0) * 0.1) }) }
        v = Volume()
        for b in 0..<20 { baixa += v.subir((0..<1600).map { 0.05 * sin(Float(b * 1600 + $0) * 0.1) }) }
        let topo = alta[1600...].map(abs).max()!, subiu = baixa[1600...].map(abs).max()! / 0.05
        print(String(format: "volume: alta vai a %.2f, baixa sobe %.1fx", topo, subiu))
        if topo > 0.86 || abs(subiu - 4) > 0.1 { falhou = true }
        exit(falhou ? 1 : 0)
    }
}
