<p align="center"><img src="docs/icon.png" width="128" alt="Ícone do Watch Mic: um relógio com um microfone na tela"></p>
<h1 align="center">Watch Mic for Mac</h1>
<p align="center"><b>O Apple Watch como microfone do Mac.</b><br>Como a Câmera de Continuidade, só que para a sua voz.</p>
<p align="center"><a href="README.md">English</a></p>

Escolha **Apple Watch** como microfone em qualquer app do Mac. Quando o app começa a ouvir, o relógio liga sozinho. Quando o app para, o relógio para também. Dá para andar pela sala e falar numa ligação, num ditado ou com um assistente de voz.

## O que ele faz

- **Nada para apertar.** O Mac abre o Watch Mic no relógio assim que um app usa o microfone.
- **Funciona em tudo.** É um microfone comum nos ajustes de Som, então qualquer app pode usar.
- **Não perde o começo da frase.** Com o Watch Mic aberto, os últimos 3 segundos ficam guardados no relógio, e ele manda a parte desde que o app abriu o microfone.
- **Mudo com um toque** no relógio. O que você fala no mudo nunca sai dele.
- **Filtro de eco** (opcional). Quando o Mac toca em caixa de som ou TV, só passa a voz perto do relógio, então você pode falar por cima. O assistente não ouve a si mesmo.
- **Economiza bateria.** Depois de 5 minutos sem uso o microfone desliga. O próximo app que precisar acorda ele de novo. Enquanto o relógio carrega ele fica ligado, porque fora do pulso o relógio se bloqueia, e bloqueado o Mac não consegue acordar o microfone.

## O que você precisa

- Apple Watch com watchOS 10 ou mais novo, no pulso e desbloqueado, e um Mac com macOS 14.4 ou mais novo (testado no macOS 27), no mesmo Wi-Fi
- [Xcode](https://apps.apple.com/app/xcode/id497799835) com a sua Conta Apple em Ajustes > Accounts. Conta gratuita serve, mas a Apple faz os apps dela pararem depois de 7 dias, e aí é só rodar o instalador de novo
- [Modo de Desenvolvedor](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device) ligado no relógio

Não existe versão na App Store. A Apple não deixa um app fechado do relógio ligar o microfone, então o Watch Mic usa a conexão de desenvolvedor do Xcode para abrir.

## Instalar

```sh
git clone https://github.com/ritteralvaro/watch-mic-for-mac.git
cd watch-mic-for-mac
./install.sh
```

O Mac pede a sua senha uma vez, para adicionar o microfone. Depois abra o Watch Mic no relógio, permita o microfone e escolha **Apple Watch** como microfone no seu app. Para atualizar, rode `git pull` e `./install.sh` de novo. Para remover, rode `./uninstall.sh`.

Velocidade, privacidade e como funciona por dentro estão no [README em inglês](README.md).

## Licença

[MIT](LICENSE). O Watch Mic não é feito nem endossado pela Apple. Apple Watch, Mac e Câmera de Continuidade são marcas da Apple Inc.
