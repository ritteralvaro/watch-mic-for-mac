#!/bin/zsh
# Testes que rodam sem o relógio: filtro de eco com ligações de verdade, driver, pacote repetido e Wi-Fi direto.
cd "$(dirname "$0")/.."
./gerar-config.sh || exit 1
FALHOU=0
mkdir -p build/t1 build/t2 build/t3
cp Teste/replay.swift build/t1/main.swift; cp Teste/repeticao.swift build/t2/main.swift; cp Teste/direto.swift build/t3/main.swift
swiftc -O -swift-version 5 -o build/teste-replay build/t1/main.swift Mac/FiltroEco.swift & 
swiftc -O -swift-version 5 -o build/teste-repeticao build/t2/main.swift Relogio/Config.swift &
swiftc -O -swift-version 5 -o build/teste-direto build/t3/main.swift Relogio/Direto.swift &
swiftc -O -swift-version 5 -o build/receptor-teste Mac/*.swift Relogio/Config.swift &
wait
build/teste-replay Teste || FALHOU=1
build/receptor-teste 48599 > build/receptor-teste.log 2>&1 & R=$!
sleep 1
build/teste-repeticao 48599 || FALHOU=1
build/teste-direto 48599 || FALHOU=1
kill $R
Driver/compilar.sh || FALHOU=1
[ $FALHOU = 0 ] && echo "TUDO OK" || { echo "FALHOU"; exit 1; }
