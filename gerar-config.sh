#!/bin/zsh
# Escreve Relogio/Config.swift: a chave que cifra a voz e onde achar o Mac. Fica só nesta máquina e no relógio.
set -e
cd "$(dirname "$0")"
. ./ajustes.sh
[ -f .chave ] || { umask 077; openssl rand -base64 32 > .chave; }
NOME=$(scutil --get LocalHostName)
IP=$(ipconfig getifaddr en0 || ipconfig getifaddr en1 || true)
ENDERECOS="\"http://$NOME.local:48484\""
[ -z "$IP" ] || ENDERECOS="$ENDERECOS, \"http://$IP:48484\""
# Troca o arquivo de uma vez: os dois instaladores podem rodar juntos e um não pode ler o do outro pela metade.
NOVO=$(mktemp build/config.XXXXXX)
cat > $NOVO <<F
enum Config {
    static let chave = "$(cat .chave)"
    static let enderecos = [$ENDERECOS]
    static let relogio = "$(cat .relogio 2>/dev/null)"
    static let app = "$ID"
}
F
mv $NOVO Relogio/Config.swift
