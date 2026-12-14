# MyPeer Finanças

**Controle suas contas, faturas e despesas com um aplicativo que funciona offline.**

O MyPeer Finanças é um app de finanças pessoais para Android e iPhone. Ele grava os lançamentos primeiro no cofre do aparelho. A sincronização cifrada é opcional e usa um servidor que você pode hospedar.

[Baixar APK de teste no GitHub Actions](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml) · [Arquitetura](docs/arquitetura.md) · [Contribuir](#contribua)

## Conheça o app

<p align="center">
  <img src="docs/imagens/resumo-claro.png" alt="Resumo em tema claro com saldo, entradas, gastos e sua evolução mensal" width="270" />
  <img src="docs/imagens/contas-escuro.png" alt="Contas em tema escuro com o saldo por conta e os últimos movimentos" width="270" />
</p>

<p align="center">
  <img src="docs/imagens/cartoes-tela-ampla.png" alt="Tela ampliada com as faturas de todos os cartões" width="690" />
</p>

*Capturas da interface do app com dados fictícios.*

| Você pode | Onde encontrar |
|---|---|
| Acompanhar o saldo, as entradas, os gastos e o consumo por fatura, com comparação mensal | **Resumo** |
| Conferir o saldo atual por conta ou consolidado e consultar as movimentações recentes | **Contas** |
| Ver parcelas, faturas e pagamentos por cartão ou no consolidado | **Cartões** |
| Registrar entradas e saídas por Pix, cartão ou voucher em reais, euros e dólares | **Novo lançamento** |
| Importar um extrato com prévia local | **Histórico → Importar extrato** |
| Cadastrar contas, definir saldo inicial e criar, renomear ou remover centros de custo | **Ajustes** |

O saldo inicial e os ajustes corrigem a posição da conta e ficam fora dos totais de entradas e gastos. Centros de custo removidos saem da lista de novos lançamentos e continuam identificáveis no histórico.

## Importação de extratos

| Formato | Perfil aceito |
|---|---|
| **CSV** | UTF-8, separado por ponto e vírgula ou vírgula. Use Data, Descrição e Valor com sinal, ou Débito e Crédito em colunas próprias. |
| **OFX** | Extrato de conta em reais, com identificadores de transação. |
| **XLSX** | Uma aba com Data, Descrição e Valor, ou com Débito e Crédito em colunas próprias. |
| **PDF** | Extrato em reais com texto selecionável e linhas de data, descrição e valor. PDF escaneado exige OCR, fora da versão atual. |

## Executar localmente

O app usa Flutter, SQLCipher e autenticação do aparelho. Use Flutter `3.50.3` e um aparelho ou simulador com bloqueio de tela. Para iPhone, use macOS e Xcode.

```sh
cd app
flutter pub get
flutter analyze
flutter test
flutter run
```

Para experimentar no Android, abra uma execução concluída de **Verificação** no GitHub Actions e baixe o artefato `mypeer-financas-android-debug`. A prévia aparece como **MyPeer Finanças Teste**, com um cofre separado, e pode ser instalada ao lado do app de distribuição. Use dados fictícios na prévia. [Ações do GitHub](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml)

O serviço de sincronização usa Go, SQLite, Docker e passkeys. Uma instância atende um titular. Cada cofre pode ser usado offline sem configurar o serviço.

```sh
cd server
go test ./...
docker compose up --build
```

O Compose local publica a porta em loopback. A configuração do domínio, TLS, credenciais e recuperação está descrita na documentação. [Arquitetura e implantação](docs/arquitetura.md)

## Contribua

Usa o app ou quer ajudar a evoluí-lo? Temos espaço para sugestões de interface, acessibilidade, suporte a layouts de extrato e correções.

1. Abra uma issue com o cenário, a versão do app e o que você esperava que acontecesse. Para importação, anexe um exemplo fictício no mesmo formato. [Abrir issue](https://github.com/baugusto/mypeer_financas/issues/new)
2. Se quiser implementar a mudança, faça um fork, crie uma branch e abra um pull request com uma descrição curta e o resultado dos testes. Para mudanças de interface, inclua uma captura com dados fictícios. [Abrir pull request](https://github.com/baugusto/mypeer_financas/pulls)

<details>
<summary>Distribuição Android para mantenedores</summary>

O APK de distribuição usa `br.com.mypeer.financas`. Atualizações no mesmo cofre exigem a mesma chave de assinatura e um número de build crescente. A substituição de uma instalação antiga depende da chave com que ela foi assinada. Preserve qualquer instalação que contenha dados necessários.

Guarde a keystore fora do Git e configure os segredos no GitHub Actions.

| Segredo | Valor |
|---|---|
| `FIN_ANDROID_KEYSTORE_BASE64` | Keystore de distribuição codificada em Base64 |
| `FIN_ANDROID_STORE_PASSWORD` | Senha da keystore |
| `FIN_ANDROID_KEY_ALIAS` | Alias da chave |
| `FIN_ANDROID_KEY_PASSWORD` | Senha da chave |

Configure a variável `FIN_ANDROID_CERT_SHA256` com o SHA-256 público do certificado. Execute manualmente **Verificação** na branch `main` para gerar `mypeer-financas-android-release`. A automação confere a assinatura antes de disponibilizar o APK.

</details>
