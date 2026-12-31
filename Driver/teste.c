// Carrega o driver como o coreaudiod faria e confere propriedades e o caminho da voz.
#include <CoreAudio/AudioServerPlugIn.h>
#include <dlfcn.h>
#include <stdio.h>
#include <unistd.h>
#define OK(c, m) do { if (!(c)) { printf("FALHOU: %s\n", m); return 1; } } while (0)
int main(int n, char **v) {
    void *l = dlopen(v[1], RTLD_NOW); OK(l, dlerror());
    void *(*f)(CFAllocatorRef, CFUUIDRef) = dlsym(l, "MicRelogio_Create"); OK(f, "sem fábrica");
    AudioServerPlugInDriverRef d = f(NULL, kAudioServerPlugInTypeUUID); OK(d, "fábrica nula");
    void *i = NULL; OK((*d)->QueryInterface(d, CFUUIDGetUUIDBytes(kAudioServerPlugInDriverInterfaceUUID), &i) == 0 && i, "interface");
    OK((*d)->Initialize(d, NULL) == 0, "iniciar");
    UInt32 sel[] = {'bcls','clas','stdv','lnam','lmak','ownd','stm#','ctrl','uid ','muid','tran','akin','clkd','livn','goin','dflt','sflt','hidn','ltnc','saft','nsrt','nsr#','dch2','srnd','ring','sact','sdir','term','schn','sfmt','pft ','sfma','pfta','dev#','box#'};
    int lidas = 0;
    for (AudioObjectID o = 1; o <= 5; o++) for (int e = 0; e < 3; e++) for (unsigned k = 0; k < sizeof sel / 4; k++) {
        AudioObjectPropertyAddress a = { sel[k], (UInt32[]){'glob','inpt','outp'}[e], 0 };
        if (!(*d)->HasProperty(d, o, 0, &a)) continue;
        UInt32 t = 0, u = 0; char b[512] = {0};
        OK((*d)->GetPropertyDataSize(d, o, 0, &a, 0, NULL, &t) == 0 && t <= sizeof b, "tamanho");
        OK((*d)->GetPropertyData(d, o, 0, &a, 0, NULL, t, &u, b) == 0 && u == t, "leitura difere do tamanho"); lidas++;
    }
    OK((*d)->StartIO(d, 4, 1) == 0 && (*d)->StartIO(d, 2, 2) == 0, "ligar");
    Float64 q1, q2; UInt64 h1, h2, s1, s2;
    (*d)->GetZeroTimeStamp(d, 2, 1, &q1, &h1, &s1); usleep(400000); (*d)->GetZeroTimeStamp(d, 4, 1, &q2, &h2, &s2);
    OK(q2 > q1 && h2 > h1 && s1 == s2, "relógio não anda");
    float x[512], y[512]; AudioServerPlugInIOCycleInfo c = {0};
    for (int b = 0; b < 300; b++) {
        c.mOutputTime.mSampleTime = b * 512; for (int j = 0; j < 512; j++) x[j] = b * 512 + j;
        (*d)->DoIOOperation(d, 4, 5, 1, 'rite' * 0 + kAudioServerPlugInIOOperationWriteMix, 512, &c, x, NULL);
    }
    c.mInputTime.mSampleTime = 299 * 512 - 100; (*d)->DoIOOperation(d, 2, 3, 2, kAudioServerPlugInIOOperationReadInput, 512, &c, y, NULL);
    for (int j = 0; j < 512; j++) OK(y[j] == 299 * 512 - 100 + j, "voz trocada");
    c.mInputTime.mSampleTime = 300 * 512 - 10; (*d)->DoIOOperation(d, 2, 3, 2, kAudioServerPlugInIOOperationReadInput, 512, &c, y, NULL);
    OK(y[9] == 300 * 512 - 1 && y[10] == 0 && y[511] == 0, "sem voz nova tem que dar silêncio");
    c.mInputTime.mSampleTime = 0; (*d)->DoIOOperation(d, 2, 3, 2, kAudioServerPlugInIOOperationReadInput, 512, &c, y, NULL);
    OK(y[5] == 0, "voz velha repetida");
    printf("driver ok: %d propriedades, voz atravessa, silêncio certo\n", lidas); return 0;
}
