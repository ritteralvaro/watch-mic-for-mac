# Valores de cada pessoa. Descobre tudo sozinho; para escolher outro, escreva em .ajustes (fora do Git). Exemplo:
#   ASSINATURA="Apple Development: voce@exemplo.com (ABCDE12345)"
#   ID=com.exemplo.watchmic
[ -f .ajustes ] && . ./.ajustes
if [ -z "$ASSINATURA" ]; then
  ASSINATURA=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Apple Development: .*\)"$/\1/p' | head -1)
fi
if [ -z "$ASSINATURA" ]; then
  echo "No Apple Development certificate. Open Xcode > Settings > Accounts, add your Apple Account, then Manage Certificates > + > Apple Development." >&2
  exit 1
fi
if [ -z "$EQUIPE" ]; then
  EQUIPE=$(security find-certificate -c "$ASSINATURA" -p | openssl x509 -noout -subject -nameopt multiline | sed -n 's/ *organizationalUnitName *= *//p' | head -1)
fi
# Único por equipe: a Apple não deixa duas contas usarem o mesmo identificador.
[ -n "$ID" ] || ID="io.github.watchmic.$(echo "$EQUIPE" | tr 'A-Z' 'a-z')"
mkdir -p build
