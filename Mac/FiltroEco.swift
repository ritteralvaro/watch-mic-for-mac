import Foundation

/// Opção "Filtro de eco": enquanto o Mac toca som, só passa voz bem mais forte que o eco dele.
/// O relógio marca a hora de cada bloco, então dá para comparar com o que o Mac tocava naquele instante,
/// por mais que o bloco demore a chegar pelo Wi-Fi.
final class FiltroEco {
    static let passo = 160            // 10 ms a 16 kHz
    private static let faixas = 1500  // 15 s de memória do que o Mac tocou
    /// O som sai da caixa (ou da TV) e chega ao pulso até este tempo depois de o Mac tocar.
    private static let antes = 50, depois = 5
    private static let silencio: Float = 0.004
    /// Quantas vezes acima do eco esperado a voz precisa estar. Medido em 29/12 com a TV LG: o eco fica em 0,1 a 0,35 do som
    /// do Mac e a voz de quem interrompe em 0,7 a 1,5. O eco esperado é o percentil 30: a voz de quem fala por cima também
    /// entra na conta, e com o percentil 60 ela dobrava o limite. Quanto mais a pessoa interrompia, mais era cortada.
    private static let folga: Float = 3.0
    /// Piso do eco: medida antiga ou de um trecho baixo não pode deixar o filtro frouxo. A voz de quem interrompe passa de 0,6.
    private let minimo: Float
    /// Aberto por este tempo depois do último som forte. Com 900, uma palavra curta deixava entrar o que o Mac falava depois.
    private static let segura = 350.0
    /// Voltou a falar dentro deste tempo: é a mesma frase. Reabre mais fácil e solta o intervalo inteiro, sem corte no meio.
    private static let frase = 1200.0
    private static let blocosDeMemoria = 24

    private let trava = NSLock()
    private var tocado = [Float](repeating: 0, count: faixas)
    private var dono = [Int](repeating: -1, count: faixas)
    private var abertoAte = -Double.infinity
    /// Últimos 280 ms, um bit por quadro: 1 é som acima do limite, e metade precisa estar acima. O eco às vezes chega tão
    /// forte quanto a voz (0,68 do som do Mac em 29/12), só que dura pouco. Com 30 ms e com 80 ms ele ainda abria o filtro.
    private var acima: UInt32 = 0
    /// O que foi segurado por último: quando a voz abre o filtro, o começo dela estava aqui.
    private var retido: [Float] = []
    private var ultimoForte = -Double.infinity
    /// Receptor reiniciado no meio de uma ligação: até ouvir o Mac, não sabe o que é eco, e segura tudo.
    private var cegoAte = -Double.infinity
    private var ouviuOMac = false
    func comecarCego(em ms: Double) { trava.lock(); cegoAte = ms + 2500; ouviuOMac = false; trava.unlock() }
    /// Eco que chega ao pulso para cada unidade tocada, um valor por meio segundo com som.
    private var razoes: [Float]
    private var meio = (id: -1, voz: Float(0), som: Float(0), quadros: 0)
    private(set) var segurou = 0.0
    private(set) var passou = 0.0
    /// Para afinar: anota só volumes (hora, relógio, Mac, passou ou não), nunca a voz.
    var anotarNiveis = false
    private var niveis = ""
    func tirarNiveis() -> String { trava.lock(); defer { niveis = ""; trava.unlock() }; return niveis }

    init(razoes: [Float] = [], minimo: Float = 0.14) { self.razoes = razoes; self.minimo = minimo }

    /// Para guardar entre uma ligação e outra: sem isso, o começo de cada uma seria às cegas.
    var aprendido: [Float] { trava.lock(); defer { trava.unlock() }; return razoes }

    /// Abaixo de 4 s de som ouvido ainda não sabe o tamanho do eco: devolve nulo e nada passa por cima do Mac.
    /// Com pouca amostra erra para o lado de segurar: em 29/12, com 2 s, calculou 0,112 para um eco de 0,184 e ele passou.
    private var acoplamento: Float? {
        guard razoes.count >= 8 else { return nil }
        return max(minimo, razoes.sorted()[razoes.count * 30 / 100])
    }

    var resumo: String {
        trava.lock()
        defer { trava.unlock() }
        return String(format: "eco %@ | segurou %.1fs | passou por cima %.1fs", acoplamento.map { String(format: "%.3f", $0) } ?? "aprendendo", segurou, passou)
    }

    /// O Mac tocou `pico` neste instante (ms).
    func tocou(_ pico: Float, em ms: Double) {
        let k = Int(ms / 10)
        guard k >= 0 else { return }
        trava.lock()
        let i = k % Self.faixas
        if dono[i] != k { dono[i] = k; tocado[i] = 0 }
        tocado[i] = max(tocado[i], pico)
        // Os 200 ms cobrem o que o Mac tocou logo antes e ainda está chegando ao pulso.
        if !ouviuOMac { ouviuOMac = true; cegoAte = min(cegoAte, ms + 200) }
        trava.unlock()
    }

    private func somPerto(_ k: Int) -> Float {
        var m: Float = 0
        for j in (k - Self.antes)...(k + Self.depois) where j >= 0 && dono[j % Self.faixas] == j { m = max(m, tocado[j % Self.faixas]) }
        return m
    }

    /// Corta de vez, não abaixa: em 29/12, com o eco 40 dB abaixo da voz, a ligação ainda o transcreveu palavra por palavra.
    /// `fimEm`: hora (ms) da última amostra do bloco.
    /// Quando abre, devolve o bloco com até 1,2 s a mais na frente: o começo da fala, segurado até dar para ter certeza.
    func filtrar(_ voz: [Float], fimEm: Double) -> [Float] {
        trava.lock()
        defer { trava.unlock() }
        var saida = voz
        let quadros = (voz.count + Self.passo - 1) / Self.passo
        var abre = [Bool](repeating: true, count: quadros), comeco: [Float] = []
        for q in 0..<quadros {
            let faixa = q * Self.passo..<min((q + 1) * Self.passo, voz.count)
            let ms = fimEm - Double(voz.count - faixa.lowerBound) / 16
            let k = Int(ms / 10)
            let som = somPerto(k)
            var m: Float = 0
            for i in faixa { m = max(m, abs(voz[i])) }
            defer {
                if anotarNiveis {
                    let t = dono[k % Self.faixas] == k ? tocado[k % Self.faixas] : 0
                    niveis += String(format: "%ld,%.4f,%.4f,%d\n", k, m, t, abre[q] ? 1 : 0)
                }
            }
            if ms < cegoAte { abre[q] = false; segurou += 0.01; continue }
            guard som > Self.silencio else { acima = 0; continue }
            aprender(k, voz: m, som: som)
            if let a = acoplamento, m > a * som * Self.folga, m > 0.004 { acima = (acima << 1 | 1) & 0xFFFFFFF } else { acima = (acima << 1) & 0xFFFFFFF }
            let mesmaFrase = ms - ultimoForte < Self.frase
            if acima & 1 == 1, acima.nonzeroBitCount >= 14 || (mesmaFrase && (acima & 0x3FF).nonzeroBitCount >= 5) {
                // Voz de verdade: solta desde o primeiro som forte dela, com 80 ms de sobra.
                if ms > abertoAte {
                    let volta = mesmaFrase ? Int(Self.frase / 10) : 32 - acima.leadingZeroBitCount - 1 + 8
                    var r = q - 1
                    while r >= max(0, q - volta), !abre[r] { abre[r] = true; segurou -= 0.01; passou += 0.01; r -= 1 }
                    if r < 0, volta > q {
                        comeco = Array(retido.suffix((volta - q) * Self.passo))
                        segurou -= Double(comeco.count) / 16000
                        passou += Double(comeco.count) / 16000
                    }
                }
                abertoAte = ms + Self.segura
                ultimoForte = ms
            }
            abre[q] = ms <= abertoAte && ms > abertoAte - Self.segura - 5000
            if abre[q] { passou += 0.01 } else { segurou += 0.01 }
        }
        // Rampa de um quadro na virada: corte seco estala.
        for q in 0..<quadros where !abre[q] {
            let ini = q * Self.passo, fim = min(ini + Self.passo, voz.count)
            let desce = q > 0 && abre[q - 1], sobe = q + 1 < quadros && abre[q + 1]
            for i in ini..<fim {
                let x = Float(i - ini) / Float(Self.passo)
                saida[i] *= max(desce ? 1 - x : 0, sobe ? x : 0)
            }
        }
        if let ultimo = abre.lastIndex(of: true) { retido = Array(voz[min((ultimo + 1) * Self.passo, voz.count)...]) } else { retido += voz }
        retido = retido.suffix(Int(Self.frase / 10) * Self.passo)
        for i in 0..<min(Self.passo, comeco.count) { comeco[i] *= Float(i) / Float(Self.passo) }
        return comeco + saida
    }

    private func aprender(_ k: Int, voz: Float, som: Float) {
        let id = k / 50
        if id != meio.id {
            if meio.quadros >= 40, meio.som > 0.02 {
                razoes.append(meio.voz / meio.som)
                if razoes.count > Self.blocosDeMemoria { razoes.removeFirst() }
            }
            meio = (id, 0, 0, 0)
        }
        meio.voz = max(meio.voz, voz)
        meio.som = max(meio.som, som)
        meio.quadros += 1
    }
}

/// Sobe a voz do pulso até 4 vezes, e menos quando ela já vem alta: o ganho fixo distorcia quem fala perto do relógio.
struct Volume {
    private var pico: Float = 0
    private var ganho: Float = 4

    mutating func subir(_ voz: [Float]) -> [Float] {
        let passo = FiltroEco.passo
        var saida = voz
        let inicios = Array(stride(from: 0, to: voz.count, by: passo))
        let picos = inicios.map { voz[$0..<min($0 + passo, voz.count)].reduce(Float(0)) { max($0, abs($1)) } }
        for (q, ini) in inicios.enumerated() {
            // Olha 10 ms à frente: baixa antes de a parte alta chegar.
            pico = max(picos[q], q + 1 < picos.count ? picos[q + 1] : 0, pico * 0.97)
            let alvo = min(4, 0.8 / max(pico, 0.001)), de = ganho
            let fim = min(ini + passo, voz.count)
            for i in ini..<fim {
                ganho = de + (alvo - de) * Float(i - ini + 1) / Float(fim - ini)
                let x = voz[i] * ganho
                saida[i] = abs(x) <= 0.85 ? x : (x < 0 ? -1 : 1) * (0.85 + 0.14 * tanh((abs(x) - 0.85) / 0.14))
            }
        }
        return saida
    }
}
