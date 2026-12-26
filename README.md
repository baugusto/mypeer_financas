# MyPeer Finanças

**Controle suas contas, faturas e despesas com um aplicativo que funciona offline.**

O MyPeer Finanças é um app de finanças pessoais para Android e iPhone. Ele grava os lançamentos primeiro no cofre do aparelho. A sincronização cifrada é opcional e usa um servidor que você pode hospedar.

[Compilações Android no GitHub Actions](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml) · [Arquitetura](docs/arquitetura.md) · [Contribuir](#contribua)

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
| Registrar entradas e saídas em reais, euros e dólares com câmbio lembrado e categoria opcional | **Novo lançamento** |
| Importar um extrato com prévia local | **Histórico → Importar extrato** |
| Cadastrar contas, definir saldo inicial e criar, renomear ou remover centros de custo | **Ajustes** |

Em **Ajustes → Categorias**, organize até cinco atalhos. No **Histórico**, selecione o centro de custo e o período da viagem para acompanhar os gastos em reais e os valores originais. As categorias e os padrões de preenchimento ficam no cofre local.

Toque em um lançamento para corrigir seus dados. O cofre preserva o original e grava a revisão. Em uma instalação sincronizada, use a versão 0.3.7 ou posterior nos aparelhos que compartilham o cofre para receber as revisões. No **Resumo**, toque nos gráficos de saldo ou consumo para consultar o relatório por dia, semana, mês, ano ou por todo o histórico. As linhas dos períodos consolidados abrem o detalhamento correspondente. Use **Centro de custo** e **Categoria** para filtrar os lançamentos e seus totais no período. Em **Sem categoria**, confira os lançamentos ainda sem classificação.

O saldo inicial e os ajustes corrigem a posição da conta e ficam fora dos totais de entradas e gastos. Centros de custo removidos saem da lista de novos lançamentos e continuam identificáveis no histórico.

## Importação de extratos

| Formato | Perfil aceito |
|---|---|
| **CSV** | UTF-8, separado por ponto e vírgula ou vírgula. Use Data, Descrição e Valor com sinal, ou Débito e Crédito em colunas próprias. |
| **CSV ARQ** | Extrato de conta em EURc no formato original do ARQ. Informe a taxa em reais paga na compra da moeda ou o custo médio. A prévia mostra o valor original e seu equivalente em reais. Compras e vendas de moeda e liquidações diárias ajustam o saldo. Tarifas entram como lançamentos. |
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

Para usar no Android, baixe `mypeer-financas-android-release` de uma execução concluída de **Verificação** com um novo número de build. Use esse canal assinado para instalar atualizações por cima do app. Para testar no desenvolvimento, use `flutter run` com dados fictícios. [Ações do GitHub](https://github.com/baugusto/mypeer_financas/actions/workflows/verify.yml)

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

O APK de distribuição usa `br.com.mypeer.financas`. O CI verifica duas compilações com números de build consecutivos e o mesmo certificado. No canal de distribuição, mantenha a mesma chave e aumente o número de build no `app/pubspec.yaml`.

A prévia antiga usa `br.com.mypeer.financas.preview`. A distribuição pode coexistir com a prévia e começa com outro cofre. Preserve a prévia com os dados até confirmar que o histórico e os saldos foram restaurados. Uma atualização direta da prévia exige a chave usada para assiná-la.

Para transferir o cofre da prévia, conclua a sincronização nela com a fila local zerada. Depois associe ao servidor o pacote de distribuição e o certificado verificado do APK assinado. Abra a distribuição, use a chave de recuperação e a passkey existentes e compare saldos, faturas e histórico com a prévia. [Configuração do servidor](docs/implantacao-srv01.md)

### Configuração inicial

Com GitHub CLI autenticado e OpenSSL disponível, execute a partir da raiz deste repositório. No Android, o Termux fornece o comando `openssl` pelo pacote `openssl-tool`.

```sh
bash scripts/configurar-assinatura-android.sh
```

O script cria a chave cifrada em `~/.config/mypeer-financas/android-distribuicao.p12`, registra o certificado público, guarda as credenciais nos segredos do GitHub Actions e dispara a compilação. Guarde uma cópia segura da chave e da senha. O aumento do número de build na branch `main` dispara a compilação assinada. Para recompilar a versão atual, execute **Verificação** manualmente na branch `main`. A automação só disponibiliza o APK quando o pacote, o build e o certificado conferem.

Para configuração manual, use os segredos abaixo e a variável `FIN_ANDROID_CERT_SHA256` com o SHA-256 público do certificado.

| Segredo | Valor |
|---|---|
| `FIN_ANDROID_KEYSTORE_BASE64` | Keystore de distribuição codificada em Base64 |
| `FIN_ANDROID_STORE_PASSWORD` | Senha da keystore |
| `FIN_ANDROID_KEY_ALIAS` | Alias da chave |
| `FIN_ANDROID_KEY_PASSWORD` | Senha da chave |

</details>
