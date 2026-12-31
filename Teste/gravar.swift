import AudioToolbox
import CoreAudio
import Foundation
// Grava do microfone virtual e diz a frequência que ouviu.
let segundos = Double(CommandLine.arguments.dropFirst().first ?? "5")!
var ouvido: [Float] = []
var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslateUIDToDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
var uid = "MicRelogio:mic" as CFString
var id = AudioDeviceID(0), n = UInt32(4)
AudioObjectGetPropertyData(1, &a, 8, &uid, &n, &id)
guard id != 0 else { print("sem aparelho"); exit(1) }
var proc: AudioDeviceIOProcID?
let q = DispatchQueue(label: "g")
print("criar", AudioDeviceCreateIOProcIDWithBlock(&proc, id, q) { _, entrada, _, _, _ in
    let b = entrada.pointee.mBuffers
    if let p = b.mData?.assumingMemoryBound(to: Float.self) { ouvido += UnsafeBufferPointer(start: p, count: Int(b.mDataByteSize) / 4) }
}, "ligar", AudioDeviceStart(id, proc))
Thread.sleep(forTimeInterval: segundos)
AudioDeviceStop(id, proc)
q.sync {}
let som = ouvido.drop { abs($0) < 0.01 }
print("primeiro som em", som.isEmpty ? -1 : Double(som.startIndex) / 48000, "s")
var cruz = 0, buracos = 0, mudo = 0
for i in som.indices.dropFirst() {
    if som[i - 1] < 0, som[i] >= 0 { cruz += 1 }
    if som[i] == 0 { mudo += 1; if mudo == 480 { buracos += 1 } } else { mudo = 0 }
}
print("quadros", ouvido.count, "com som", som.count, "Hz", som.isEmpty ? 0 : Double(cruz) / (Double(som.count) / 48000), "pico", ouvido.map(abs).max() ?? 0, "silêncios no meio", buracos)
