import AVFoundation
import CoreAudio
import Foundation

/// Ouve o que o Mac está tocando, só o volume a cada 10 ms, para o filtro de eco. Nada é gravado nem sai daqui.
/// Precisa da permissão "Gravação de áudio do sistema", que o macOS pede na primeira vez.
final class SomDoMac {
    private var toque = AudioObjectID(0)
    private var aparelho = AudioObjectID(0)
    private var rotina: AudioDeviceIOProcID?
    private let fila = DispatchQueue(label: "som-do-mac", qos: .userInteractive)
    private(set) var ligado = false

    // Não há chamada pública para saber se a permissão foi dada: sem ela o som só chega em silêncio.
    private typealias Ver = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Pedir = @convention(c) (CFString, CFDictionary?, @escaping (Bool) -> Void) -> Void
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let servico = "kTCCServiceAudioCapture" as CFString

    static var liberado: Bool {
        guard let f = dlsym(tcc, "TCCAccessPreflight") else { return false }
        return unsafeBitCast(f, to: Ver.self)(servico, nil) == 0
    }

    static func pedir(_ depois: @escaping (Bool) -> Void) {
        guard let f = dlsym(tcc, "TCCAccessRequest") else { return depois(false) }
        unsafeBitCast(f, to: Pedir.self)(servico, nil, depois)
    }

    /// `ouvir`: volume de cada pedaço de 10 ms e a hora dele, em ms.
    func ligar(_ ouvir: @escaping (Float, Double) -> Void) -> String? {
        guard !ligado else { return nil }
        // Fora o próprio receptor: ele toca a voz do relógio, e ela não é eco.
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var pid = getpid(), eu = AudioObjectID(0), n = UInt32(4)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 4, &pid, &n, &eu)
        guard eu != 0 else { return "não achei o próprio receptor" }
        let d = CATapDescription(stereoGlobalTapButExcludeProcesses: [eu])
        d.uuid = UUID()
        d.isPrivate = true
        d.muteBehavior = .unmuted
        var e = AudioHardwareCreateProcessTap(d, &toque)
        guard e == noErr else { return "sem acesso ao som do Mac (\(e))" }
        let c: [String: Any] = [
            kAudioAggregateDeviceNameKey: "MicRelogio eco", kAudioAggregateDeviceUIDKey: "MicRelogio:eco:\(getpid())",
            kAudioAggregateDeviceIsPrivateKey: true, kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: d.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        e = AudioHardwareCreateAggregateDevice(c as CFDictionary, &aparelho)
        guard e == noErr else { desligar(); return "não juntei o som do Mac (\(e))" }
        a = AudioObjectPropertyAddress(mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var f = AudioStreamBasicDescription()
        n = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        AudioObjectGetPropertyData(toque, &a, 0, nil, &n, &f)
        guard f.mSampleRate > 0, f.mFormatFlags & kAudioFormatFlagIsFloat != 0 else { desligar(); return "formato do som inesperado" }
        let taxa = f.mSampleRate
        e = AudioDeviceCreateIOProcIDWithBlock(&rotina, aparelho, fila) { agora, entrada, quando, _, _ in
            let atraso = Double(AudioConvertHostTimeToNanos(agora.pointee.mHostTime &- quando.pointee.mHostTime)) / 1e6
            let inicio = Date().timeIntervalSince1970 * 1000 - (atraso < 1000 ? atraso : 0)
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: entrada)) {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self), b.mNumberChannels > 0 else { continue }
                let canais = Int(b.mNumberChannels), quadros = Int(b.mDataByteSize) / 4 / canais, passo = Int(taxa / 100)
                for q in stride(from: 0, to: quadros, by: passo) {
                    var pico: Float = 0
                    for i in q * canais..<min(q + passo, quadros) * canais { pico = max(pico, abs(p[i])) }
                    ouvir(pico, inicio + Double(q) / taxa * 1000)
                }
            }
        }
        if e == noErr { e = AudioDeviceStart(aparelho, rotina) }
        guard e == noErr else { desligar(); return "não ouvi o som do Mac (\(e))" }
        ligado = true
        return nil
    }

    func desligar() {
        if aparelho != 0 {
            if let r = rotina { AudioDeviceStop(aparelho, r); AudioDeviceDestroyIOProcID(aparelho, r) }
            AudioHardwareDestroyAggregateDevice(aparelho)
        }
        if toque != 0 { AudioHardwareDestroyProcessTap(toque) }
        rotina = nil
        aparelho = 0
        toque = 0
        ligado = false
    }
}
