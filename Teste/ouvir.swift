import AVFoundation
import CoreAudio
// Grava o que o Mac recebe do microfone Apple Watch: espera a primeira fala (até 4 min) e guarda 20 s.
// Direto do aparelho: o ffmpeg perdia 11% das amostras e a gravação chiava.
// Uso: ouvir arquivo.wav
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
var u = "MicRelogio:mic" as CFString, id = AudioDeviceID(0), n = UInt32(4)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 8, &u, &n, &id)
a = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
var taxa = 0.0; n = 8; AudioObjectGetPropertyData(id, &a, 0, nil, &n, &taxa)
var tudo: [Float] = []; tudo.reserveCapacity(Int(taxa) * 40); var prox = -1.0, pulos = 0, canais = 1
let fila = DispatchQueue(label: "g")
var p: AudioDeviceIOProcID?
AudioDeviceCreateIOProcIDWithBlock(&p, id, fila) { _, e, t, _, _ in
    let b = e.pointee.mBuffers; canais = Int(b.mNumberChannels); let q = Int(b.mDataByteSize) / 4 / canais
    guard let d = b.mData?.assumingMemoryBound(to: Float.self) else { return }
    if prox >= 0, abs(t.pointee.mSampleTime - prox) > 0.5 { pulos += 1 }
    prox = t.pointee.mSampleTime + Double(q)
    for i in 0..<q { tudo.append(d[i * canais]) }
}
var falou = -1
AudioDeviceStart(id, p)
for _ in 0..<480 {
    Thread.sleep(forTimeInterval: 0.5)
    let (total, ultimos) = fila.sync { (tudo.count, Array(tudo.suffix(Int(taxa / 2)))) }
    if falou < 0 {
        let q = Int(taxa / 100), altos = stride(from: 0, to: ultimos.count - q, by: q).filter { i in ultimos[i..<i + q].contains { abs($0) > 0.12 } }.count
        if altos >= 15 { falou = max(0, total - Int(taxa * 1.5)) } else { fila.sync { if tudo.count > Int(taxa * 10) { tudo.removeFirst(tudo.count - Int(taxa * 3)) } } }
    } else if total - falou >= Int(taxa * 20) { break }
}
AudioDeviceStop(id, p); Thread.sleep(forTimeInterval: 0.2)
guard falou >= 0 else { print("ninguém falou em 4 min, nada gravado"); exit(1) }
tudo.removeFirst(falou)
print("segundos", Double(tudo.count) / taxa, "pulos", pulos)
// Dentro de função: só ao sair dela o arquivo é fechado, e sem isso o QuickTime recusa (erro -12842).
func guardar() {
    let f = try! AVAudioFile(forWriting: URL(fileURLWithPath: CommandLine.arguments[1]), settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: taxa, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16])
    let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(tudo.count))!
    b.frameLength = b.frameCapacity; for i in 0..<tudo.count { b.floatChannelData![0][i] = tudo[i] }
    try! f.write(from: b)
}
guardar()
