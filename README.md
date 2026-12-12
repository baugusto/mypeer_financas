# MyPeer Finanças

Aplicativo financeiro local-first para Android e iPhone. O domínio reservado para sincronização e recuperação é **fin.mypeer.com.br**.

## Desenvolvimento

O aplicativo Flutter está em [app](app). A interface usa Geist Sans, a paleta do Conversational Wise e adapta o fluxo de lançamento ao tamanho da tela.

O repositório oferece o fluxo local de lançamentos, histórico, faturas, parcelamento, moedas e importação de CSV, OFX, XLSX e PDF de texto, além do serviço de sincronização cifrada. A integração precisa ser validada com os apps assinados e os dois aparelhos antes de uso com dados reais.

## Contas e saldos

Em **Ajustes → Nova conta**, cadastre conta corrente, conta investimento, cartão de crédito, cartão de débito, cofrinho ou outras contas. Use **Ajustes → Novo centro de custo** para acrescentar opções aos lançamentos. Bancos usados na primeira versão aparecem em Ajustes e podem ser renomeados. É possível arquivar uma conta e reativá-la depois, com o saldo e histórico preservados.

O saldo inicial é informado em reais na data-base, antes dos movimentos daquele dia. Os movimentos anteriores continuam no histórico. Use **Ajustar saldo** no menu da conta para registrar uma diferença positiva ou negativa com data e motivo. Saldo inicial e ajustes entram no saldo sem compor entradas e gastos do mês.

**Contas** mostra o saldo de hoje e os últimos movimentos que alteraram o caixa. Em **Cartões**, acompanhe uma fatura ou o total em aberto de todos os cartões. Selecione a conta de origem ao pagar uma fatura.

Cada pessoa pode instalar o app e operar seu cofre offline. A sincronização atual é individual e cada instância do servidor atende um titular. Atualize todos os aparelhos do mesmo cofre antes de sincronizar o cadastro de contas.

## Executar

    cd app
    flutter pub get
    flutter analyze
    flutter test
    flutter run

Use um dispositivo com bloqueio de tela configurado. O aplicativo mantém uma base SQLCipher por instalação, com chave protegida pelo sistema operacional.

O [GitHub Actions](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml) disponibiliza `mypeer-financas-android-debug` por 14 dias nos builds da branch `main`. O APK **MyPeer Finanças Teste** usa `br.com.mypeer.financas.preview`, com um cofre independente, e instala em paralelo ao app anterior. Use dados sintéticos. Se o Android recusar a instalação sobre uma prévia anterior pela diferença de assinatura, preserve qualquer instalação que contenha dados necessários.

## Distribuição Android

O APK de distribuição usa `br.com.mypeer.financas`. Para gerar versões que o Android aceite como atualização no mesmo cofre, use sempre a mesma chave privada e um número de build crescente. Os APKs antigos do CI foram compilados com chaves de teste. Atualizar uma instalação antiga no lugar depende da chave que a assinou. Preserve o aparelho com acesso ao cofre anterior.

O mantenedor guarda a keystore de distribuição fora do Git e configura estes segredos do GitHub Actions.

| Segredo | Valor |
|---|---|
| `FIN_ANDROID_KEYSTORE_BASE64` | Keystore de distribuição codificada em Base64. |
| `FIN_ANDROID_STORE_PASSWORD` | Senha da keystore. |
| `FIN_ANDROID_KEY_ALIAS` | Alias da chave. |
| `FIN_ANDROID_KEY_PASSWORD` | Senha da chave. |

Configure a variável `FIN_ANDROID_CERT_SHA256` com o SHA-256 público do certificado. Execute manualmente **Verificação** na branch `main` para gerar `mypeer-financas-android-release`. O job confere o certificado do APK antes de disponibilizar o artefato.

A arquitetura e os critérios de entrega estão em [docs/arquitetura.md](docs/arquitetura.md).

Para testar o serviço:

    cd server
    go test ./...
    docker compose up --build

O Compose mantém a porta em loopback. Em produção, o tráfego passa pelo Traefik e pelo domínio configurado.
