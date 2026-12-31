import CryptoKit
import Foundation

// Manda pacotes para um receptor de teste e confere quais ele aceita. Uso: repeticao porta
let base = URL(string: "http://127.0.0.1:\(CommandLine.arguments[1])/audio")!
let certa = SymmetricKey(data: Data(base64Encoded: Config.chave)!)
func pacote(idade: Double, chave: SymmetricKey) -> Data {
    let json = try! JSONSerialization.data(withJSONObject: ["s": "teste", "i": -1, "de": -1, "t": Date().timeIntervalSince1970 * 1000 - idade, "ev": [String]()])
    var claro = Data()
    withUnsafeBytes(of: UInt32(json.count).littleEndian) { claro.append(contentsOf: $0) }
    return try! AES.GCM.seal(claro + json, using: chave).combined!
}
func mandar(_ corpo: Data) async -> Int {
    var p = URLRequest(url: base); p.httpMethod = "POST"; p.httpBody = corpo; p.timeoutInterval = 5
    return ((try? await URLSession.shared.data(for: p))?.1 as? HTTPURLResponse)?.statusCode ?? 0
}
let bom = pacote(idade: 0, chave: certa)
var falhou = false
for (nome, corpo, espera) in [("novo", bom, 204), ("o mesmo de novo", bom, 403), ("outro novo", pacote(idade: 3000, chave: certa), 204),
                              ("velho, de 20 s", pacote(idade: 20_000, chave: certa), 403), ("do futuro", pacote(idade: -20_000, chave: certa), 403),
                              ("chave errada", pacote(idade: 0, chave: SymmetricKey(size: .bits256)), 403), ("lixo", Data([1, 2, 3]), 403)] {
    let veio = await mandar(corpo)
    print("\(veio == espera ? "ok    " : "FALHOU") \(nome): \(veio)")
    if veio != espera { falhou = true }
}
exit(falhou ? 1 : 0)
