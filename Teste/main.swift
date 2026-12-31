import Foundation

// Tom de 440 Hz pelo mesmo Envio do relógio: só sai quando um programa abre o microfone.
// "mudo": no 1º uso fica mudo de 2 a 4,5 s; no 2º fica mudo em 1 s e não desfaz; o 3º tem de sair com som.
let envio = Envio()
var usos = 0
var emUso = false
envio.aoMudar = { s in
    guard CommandLine.arguments.contains("mudo"), s.emUso != emUso else { return }
    emUso = s.emUso
    guard emUso else { return }
    usos += 1
    if usos == 1 {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { envio.calar(true) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) { envio.calar(false) }
    }
    if usos == 2 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { envio.calar(true) } }
}
var fase = 0.0
let tom = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "tom"))
tom.schedule(deadline: .now(), repeating: 0.1)
tom.setEventHandler {
    var pcm = Data()
    for _ in 0..<1600 {
        var v = Int16(sin(fase) * 6000).littleEndian
        fase += 2 * .pi * 440 / 16000
        withUnsafeBytes(of: &v) { pcm.append(contentsOf: $0) }
    }
    envio.receber(pcm)
}
tom.resume()
DispatchQueue.main.asyncAfter(deadline: .now() + 24) { envio.anotar("fim") }
DispatchQueue.main.asyncAfter(deadline: .now() + 25) { exit(0) }
dispatchMain()
