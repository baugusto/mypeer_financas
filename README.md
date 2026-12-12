# MyPeer Finanças

Aplicativo financeiro local-first para Android e iPhone. O domínio reservado para sincronização e recuperação é **fin.mypeer.com.br**.

## Desenvolvimento

O aplicativo Flutter está em [app](app). A interface usa Geist Sans, a paleta do Conversational Wise e adapta o fluxo de lançamento ao tamanho da tela.

    cd app
    flutter pub get
    flutter analyze
    flutter test
    flutter run

Use um dispositivo com bloqueio de tela configurado. O aplicativo mantém uma base SQLCipher por instalação, com chave protegida pelo sistema operacional.

A arquitetura e os critérios de entrega estão em [docs/arquitetura.md](docs/arquitetura.md). Utilize dados sintéticos durante o desenvolvimento.
