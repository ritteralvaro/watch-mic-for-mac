import CoreAudio
import Foundation
// Abre o microfone Apple Watch e conta os buracos (silêncio absoluto) depois da primeira voz. Não grava nada.
// Uso: buracos segundos
let segundos = Double(CommandLine.arguments.dropFirst().first ?? "50")!
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
var u = "MicRelogio:mic" as CFString, id = AudioDeviceID(0), n = UInt32(4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 8, &u, &n, &id)
guard id != 0 else { print("microfone não instalado"); exit(1) }
let taxa = 48_000.0, minimo = Int(taxa * 0.02)
var comecou = -1, total = 0, zeros = 0, buracos: [Int] = []
let fila = DispatchQueue(label: "b")
var p: AudioDeviceIOProcID?
AudioDeviceCreateIOProcIDWithBlock(&p, id, fila) { _, e, _, _, _ in
    let b = e.pointee.mBuffers
    guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { return }
    for i in 0..<Int(b.mDataByteSize) / 4 {
        total += 1
        if d[i] == 0 { zeros += 1; continue }
        if comecou < 0 { comecou = total } else if zeros >= minimo { buracos.append(zeros) }
        zeros = 0
    }
}
AudioDeviceStart(id, p)
Thread.sleep(forTimeInterval: segundos)
AudioDeviceStop(id, p)
fila.sync {
    guard comecou >= 0 else { print("nenhuma voz em \(segundos) s"); exit(1) }
    let ms = buracos.map { Int(Double($0) / 48) }
    print(String(format: "primeira voz %.2f s | ouvidos %.1f s | buracos %d, somando %d ms, maior %d ms", Double(comecou) / taxa, Double(total - comecou) / taxa, ms.count, ms.reduce(0, +), ms.max() ?? 0))
}
