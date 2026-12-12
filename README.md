# MyPeer Finanças

Aplicativo financeiro local-first para Android e iPhone. O domínio reservado para sincronização e recuperação é **fin.mypeer.com.br**.

## Desenvolvimento

O aplicativo Flutter está em [app](app). A interface usa Geist Sans, a paleta do Conversational Wise e adapta o fluxo de lançamento ao tamanho da tela.

O repositório oferece o fluxo local de lançamentos, histórico, faturas, parcelamento, moedas e importação de CSV e OFX, além do serviço de sincronização cifrada. A integração precisa ser validada com os apps assinados e os dois aparelhos antes de uso com dados reais.

## Contas e saldos

Em **Ajustes → Nova conta**, cadastre sua conta corrente, carteira, investimento ou cartão. Cada instalação começa com um cofre próprio. Na atualização da primeira versão, bancos usados em lançamentos aparecem em Ajustes e podem ser renomeados. É possível arquivar uma conta e reativá-la depois, com o saldo e histórico preservados.

O saldo inicial é informado em reais na data-base, antes dos movimentos daquele dia. Os movimentos anteriores continuam no histórico. Use **Ajustar saldo** no menu da conta para registrar uma diferença positiva ou negativa com data e motivo. Saldo inicial e ajustes entram no saldo sem compor entradas e gastos do mês.

Para acompanhar uma fatura em separado, cadastre um **Cartão de crédito** e selecione a conta de origem ao pagar a fatura. O tipo **Conta e cartão** mantém ambos no mesmo cadastro.

Cada pessoa pode instalar o app e operar seu cofre offline. A sincronização atual é individual e cada instância do servidor atende um titular. Atualize todos os aparelhos do mesmo cofre antes de sincronizar o cadastro de contas.

## Executar

    cd app
    flutter pub get
    flutter analyze
    flutter test
    flutter run

Use um dispositivo com bloqueio de tela configurado. O aplicativo mantém uma base SQLCipher por instalação, com chave protegida pelo sistema operacional.

O [GitHub Actions](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml) disponibiliza o artefato `mypeer-financas-android-debug` nos builds da branch `main`, por 14 dias. Use esse APK de desenvolvimento com dados sintéticos. O Android só atualiza um APK instalado quando as assinaturas coincidem. Se a atualização for recusada, preserve a instalação que contém seu cofre.

A arquitetura e os critérios de entrega estão em [docs/arquitetura.md](docs/arquitetura.md).

Para testar o serviço:

    cd server
    go test ./...
    docker compose up --build

O Compose mantém a porta em loopback. Em produção, o tráfego passa pelo Traefik e pelo domínio configurado.
