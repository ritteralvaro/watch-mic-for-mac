// Dois aparelhos virtuais com o mesmo relógio de áudio: o microfone "Apple Watch",
// que os programas veem, e uma entrada escondida, onde o receptor toca a voz.
// O que é tocado na escondida no instante T é o que o microfone entrega em T.
#include <CoreAudio/AudioServerPlugIn.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>

enum { kMic = 2, kMicStream = 3, kFeed = 4, kFeedStream = 5 };
#define TAXA 48000.0
#define PERIODO 16384
#define ANEL 65536

static AudioServerPlugInHostRef gHost;
static atomic_uint gRefs = 1;
static pthread_mutex_t gTrava = PTHREAD_MUTEX_INITIALIZER;
static UInt32 gRodando[2];
static _Atomic UInt64 gAncora, gSemente = 1;
static double gTicksPorQuadro;
static float gAnel[ANEL];
static _Atomic SInt64 gInicio, gFim;

static int ehAparelho(AudioObjectID o) { return o == kMic || o == kFeed; }
static int ehFluxo(AudioObjectID o) { return o == kMicStream || o == kFeedStream; }

static AudioStreamBasicDescription formato(void) {
    AudioStreamBasicDescription f = { TAXA, kAudioFormatLinearPCM,
        kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked, 4, 1, 4, 1, 32, 0 };
    return f;
}

// Um só lugar responde todas as propriedades. Com out nulo, devolve só o tamanho.
#define DEVOLVE(tipo, valor) do { tipo v_ = (valor); *usado = sizeof v_; \
    if (out) { if (cabe < sizeof v_) return kAudioHardwareBadPropertySizeError; memcpy(out, &v_, sizeof v_); } return 0; } while (0)
#define DEVOLVE_LISTA(tipo, n, ...) do { tipo v_[] = { __VA_ARGS__ }; UInt32 q_ = (n); \
    if (out && cabe / sizeof(tipo) < q_) q_ = cabe / sizeof(tipo); *usado = q_ * sizeof(tipo); \
    if (out) memcpy(out, v_, *usado); return 0; } while (0)
#define DEVOLVE_TEXTO(texto) do { *usado = sizeof(CFStringRef); \
    if (out) { if (cabe < sizeof(CFStringRef)) return kAudioHardwareBadPropertySizeError; \
        *(CFStringRef *)out = CFStringCreateWithCString(NULL, texto, kCFStringEncodingUTF8); } return 0; } while (0)

static OSStatus ler(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qt, const void *q,
                    UInt32 cabe, UInt32 *usado, void *out) {
    int entrada = a->mScope != kAudioObjectPropertyScopeOutput, saida = a->mScope != kAudioObjectPropertyScopeInput;
    if (o == kAudioObjectPlugInObject) switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: DEVOLVE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: DEVOLVE(AudioClassID, kAudioPlugInClassID);
        case kAudioObjectPropertyOwner: DEVOLVE(AudioObjectID, kAudioObjectUnknown);
        case kAudioObjectPropertyManufacturer: DEVOLVE_TEXTO("Watch Mic");
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList: DEVOLVE_LISTA(AudioObjectID, 2, kMic, kFeed);
        case kAudioPlugInPropertyBoxList: *usado = 0; return 0;
        case kAudioPlugInPropertyTranslateUIDToBox: DEVOLVE(AudioObjectID, kAudioObjectUnknown);
        case kAudioPlugInPropertyTranslateUIDToDevice: {
            AudioObjectID r = kAudioObjectUnknown;
            if (out) {
                if (qt < sizeof(CFStringRef) || !q) return kAudioHardwareBadPropertySizeError;
                CFStringRef uid = *(const CFStringRef *)q;
                if (uid && CFEqual(uid, CFSTR("MicRelogio:mic"))) r = kMic;
                else if (uid && CFEqual(uid, CFSTR("MicRelogio:feed"))) r = kFeed;
            }
            DEVOLVE(AudioObjectID, r);
        }
        case kAudioPlugInPropertyResourceBundle: DEVOLVE_TEXTO("");
        default: return kAudioHardwareUnknownPropertyError;
    }
    if (ehAparelho(o)) {
        int mic = o == kMic, temFluxo = mic ? entrada : saida;
        switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: DEVOLVE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: DEVOLVE(AudioClassID, kAudioDeviceClassID);
        case kAudioObjectPropertyOwner: DEVOLVE(AudioObjectID, kAudioObjectPlugInObject);
        case kAudioObjectPropertyName: DEVOLVE_TEXTO(mic ? "Apple Watch" : "Apple Watch (interno)");
        case kAudioObjectPropertyManufacturer: DEVOLVE_TEXTO("Watch Mic");
        case kAudioObjectPropertyOwnedObjects:
        case kAudioDevicePropertyStreams: DEVOLVE_LISTA(AudioObjectID, temFluxo ? 1 : 0, mic ? kMicStream : kFeedStream);
        case kAudioObjectPropertyControlList: *usado = 0; return 0;
        case kAudioDevicePropertyDeviceUID: DEVOLVE_TEXTO(mic ? "MicRelogio:mic" : "MicRelogio:feed");
        case kAudioDevicePropertyModelUID: DEVOLVE_TEXTO("MicRelogio");
        case kAudioDevicePropertyTransportType: DEVOLVE(UInt32, kAudioDeviceTransportTypeVirtual);
        case kAudioDevicePropertyRelatedDevices: DEVOLVE_LISTA(AudioObjectID, 1, o);
        case kAudioDevicePropertyClockDomain: DEVOLVE(UInt32, 0);
        case kAudioDevicePropertyDeviceIsAlive: DEVOLVE(UInt32, 1);
        case kAudioDevicePropertyDeviceIsRunning: DEVOLVE(UInt32, gRodando[!mic] > 0);
        case kAudioDevicePropertyDeviceCanBeDefaultDevice: DEVOLVE(UInt32, mic && entrada);
        case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: DEVOLVE(UInt32, 0);
        case kAudioDevicePropertyIsHidden: DEVOLVE(UInt32, !mic);
        case kAudioDevicePropertyLatency:
        case kAudioDevicePropertySafetyOffset: DEVOLVE(UInt32, 0);
        case kAudioDevicePropertyNominalSampleRate: DEVOLVE(Float64, TAXA);
        case kAudioDevicePropertyAvailableNominalSampleRates: DEVOLVE_LISTA(AudioValueRange, 1, { TAXA, TAXA });
        case kAudioDevicePropertyPreferredChannelsForStereo: DEVOLVE_LISTA(UInt32, 2, 1, 1);
        case kAudioDevicePropertyPreferredChannelLayout: {
            AudioChannelLayout l = { .mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions, .mNumberChannelDescriptions = 1 };
            l.mChannelDescriptions[0].mChannelLabel = kAudioChannelLabel_Mono;
            DEVOLVE(AudioChannelLayout, l);
        }
        case kAudioDevicePropertyZeroTimeStampPeriod: DEVOLVE(UInt32, PERIODO);
        default: return kAudioHardwareUnknownPropertyError;
        }
    }
    if (ehFluxo(o)) switch (a->mSelector) {
        case kAudioObjectPropertyBaseClass: DEVOLVE(AudioClassID, kAudioObjectClassID);
        case kAudioObjectPropertyClass: DEVOLVE(AudioClassID, kAudioStreamClassID);
        case kAudioObjectPropertyOwner: DEVOLVE(AudioObjectID, o - 1);
        case kAudioObjectPropertyOwnedObjects: *usado = 0; return 0;
        case kAudioStreamPropertyIsActive: DEVOLVE(UInt32, 1);
        case kAudioStreamPropertyDirection: DEVOLVE(UInt32, o == kMicStream);
        case kAudioStreamPropertyTerminalType:
            DEVOLVE(UInt32, o == kMicStream ? kAudioStreamTerminalTypeMicrophone : kAudioStreamTerminalTypeLine);
        case kAudioStreamPropertyStartingChannel: DEVOLVE(UInt32, 1);
        case kAudioStreamPropertyLatency: DEVOLVE(UInt32, 0);
        case kAudioStreamPropertyVirtualFormat:
        case kAudioStreamPropertyPhysicalFormat: DEVOLVE(AudioStreamBasicDescription, formato());
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:
            DEVOLVE_LISTA(AudioStreamRangedDescription, 1, { formato(), { TAXA, TAXA } });
        default: return kAudioHardwareUnknownPropertyError;
    }
    return kAudioHardwareBadObjectError;
}

static HRESULT consultar(void *d, REFIID iid, LPVOID *out) {
    CFUUIDRef u = CFUUIDCreateFromUUIDBytes(NULL, iid);
    int serve = CFEqual(u, IUnknownUUID) || CFEqual(u, kAudioServerPlugInDriverInterfaceUUID);
    CFRelease(u);
    *out = serve ? d : NULL;
    if (serve) atomic_fetch_add(&gRefs, 1);
    return serve ? S_OK : E_NOINTERFACE;
}
static ULONG reter(void *d) { return atomic_fetch_add(&gRefs, 1) + 1; }
static ULONG soltar(void *d) { return atomic_fetch_sub(&gRefs, 1) - 1; }

static OSStatus iniciar(AudioServerPlugInDriverRef d, AudioServerPlugInHostRef h) {
    gHost = h;
    mach_timebase_info_data_t t;
    mach_timebase_info(&t);
    gTicksPorQuadro = 1e9 * t.denom / t.numer / TAXA;
    return 0;
}
static OSStatus criar(AudioServerPlugInDriverRef d, CFDictionaryRef x, const AudioServerPlugInClientInfo *c, AudioObjectID *o) {
    return kAudioHardwareUnsupportedOperationError;
}
static OSStatus destruir(AudioServerPlugInDriverRef d, AudioObjectID o) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus cliente(AudioServerPlugInDriverRef d, AudioObjectID o, const AudioServerPlugInClientInfo *c) {
    return ehAparelho(o) ? 0 : kAudioHardwareBadObjectError;
}
static OSStatus configurar(AudioServerPlugInDriverRef d, AudioObjectID o, UInt64 a, void *i) {
    return ehAparelho(o) ? 0 : kAudioHardwareBadObjectError;
}

static Boolean tem(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a) {
    UInt32 n;
    return a && ler(o, a, 0, NULL, 0, &n, NULL) == 0;
}
static OSStatus podeGravar(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a, Boolean *r) {
    UInt32 n;
    *r = 0;
    return ler(o, a, 0, NULL, 0, &n, NULL);
}
static OSStatus tamanho(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                        UInt32 qt, const void *q, UInt32 *n) {
    return ler(o, a, qt, q, 0, n, NULL);
}
static OSStatus valor(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                      UInt32 qt, const void *q, UInt32 cabe, UInt32 *n, void *out) {
    return ler(o, a, qt, q, cabe, n, out);
}
// Só existe um formato: aceita que "gravem" o que já vale e recusa o resto.
static OSStatus gravar(AudioServerPlugInDriverRef d, AudioObjectID o, pid_t p, const AudioObjectPropertyAddress *a,
                       UInt32 qt, const void *q, UInt32 n, const void *v) {
    if (a->mSelector == kAudioDevicePropertyNominalSampleRate && n == sizeof(Float64))
        return *(const Float64 *)v == TAXA ? 0 : kAudioHardwareIllegalOperationError;
    if (a->mSelector == kAudioStreamPropertyVirtualFormat || a->mSelector == kAudioStreamPropertyPhysicalFormat) {
        const AudioStreamBasicDescription *f = v;
        return n == sizeof *f && f->mSampleRate == TAXA && f->mChannelsPerFrame == 1 ? 0 : kAudioDeviceUnsupportedFormatError;
    }
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus ligar(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c) {
    if (!ehAparelho(o)) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gTrava);
    if (gRodando[0] + gRodando[1] == 0) {
        atomic_store(&gInicio, 0);
        atomic_store(&gFim, 0);
        atomic_store(&gAncora, mach_absolute_time());
        atomic_fetch_add(&gSemente, 1);
    }
    gRodando[o == kFeed]++;
    pthread_mutex_unlock(&gTrava);
    return 0;
}
static OSStatus desligar(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c) {
    if (!ehAparelho(o)) return kAudioHardwareBadObjectError;
    pthread_mutex_lock(&gTrava);
    if (gRodando[o == kFeed]) gRodando[o == kFeed]--;
    pthread_mutex_unlock(&gTrava);
    return 0;
}
static OSStatus relogio(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, Float64 *quadro, UInt64 *host, UInt64 *semente) {
    if (!ehAparelho(o)) return kAudioHardwareBadObjectError;
    UInt64 ancora = atomic_load(&gAncora);
    double porPeriodo = gTicksPorQuadro * PERIODO;
    UInt64 n = (UInt64)((mach_absolute_time() - ancora) / porPeriodo);
    *quadro = (Float64)(n * PERIODO);
    *host = ancora + (UInt64)(n * porPeriodo);
    *semente = atomic_load(&gSemente);
    return 0;
}
static OSStatus fara(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, UInt32 op, Boolean *sim, Boolean *noLugar) {
    *sim = (o == kMic && op == kAudioServerPlugInIOOperationReadInput) || (o == kFeed && op == kAudioServerPlugInIOOperationWriteMix);
    *noLugar = 1;
    return ehAparelho(o) ? 0 : kAudioHardwareBadObjectError;
}
static OSStatus antes(AudioServerPlugInDriverRef d, AudioObjectID o, UInt32 c, UInt32 op, UInt32 n, const AudioServerPlugInIOCycleInfo *i) { return 0; }
static OSStatus fazer(AudioServerPlugInDriverRef d, AudioObjectID o, AudioObjectID s, UInt32 c, UInt32 op, UInt32 n,
                      const AudioServerPlugInIOCycleInfo *ciclo, void *principal, void *secundario) {
    float *x = principal;
    if (!x) return 0;
    if (o == kFeed && op == kAudioServerPlugInIOOperationWriteMix) {
        SInt64 t = (SInt64)ciclo->mOutputTime.mSampleTime;
        if (t < 0) return 0;
        if (t != atomic_load(&gFim)) atomic_store(&gInicio, t);
        for (UInt32 i = 0; i < n; i++) gAnel[(t + i) % ANEL] = x[i];
        atomic_store(&gFim, t + n);
    } else if (o == kMic && op == kAudioServerPlugInIOOperationReadInput) {
        SInt64 t = (SInt64)ciclo->mInputTime.mSampleTime, fim = atomic_load(&gFim), ini = atomic_load(&gInicio);
        if (fim - ANEL > ini) ini = fim - ANEL;
        for (UInt32 i = 0; i < n; i++) x[i] = t + i >= ini && t + i < fim ? gAnel[(t + i) % ANEL] : 0;
    }
    return 0;
}

static AudioServerPlugInDriverInterface gInterface = {
    NULL, consultar, reter, soltar, iniciar, criar, destruir, cliente, cliente, configurar, configurar,
    tem, podeGravar, tamanho, valor, gravar, ligar, desligar, relogio, fara, antes, fazer, antes,
};
static AudioServerPlugInDriverInterface *gPonteiro = &gInterface;

__attribute__((visibility("default"))) void *MicRelogio_Create(CFAllocatorRef a, CFUUIDRef tipo) {
    return CFEqual(tipo, kAudioServerPlugInTypeUUID) ? &gPonteiro : NULL;
}
