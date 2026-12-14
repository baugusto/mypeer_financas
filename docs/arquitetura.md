# Arquitetura

O app Flutter roda em Android e iPhone. A conta de sincronização usa o RP ID `fin.mypeer.com.br`. O app pode ser inicializado, desbloqueado e usado sem servidor.

## Cofre no aparelho

- O banco usa SQLCipher e uma chave aleatória de 256 bits por instalação. O app verifica a disponibilidade do SQLCipher ao abrir o banco. O arquivo e o WAL estão no diretório privado, excluído dos backups automáticos do sistema.
- O Android usa armazenamento de chave associado à autenticação por operação. O iOS usa a classe do Keychain que exige código do aparelho e uma política de presença. O app oculta o cofre ao perder o primeiro plano e exige uma nova autenticação local na abertura ou no retorno. Enquanto o seletor ou o prompt de passkey estiver em uso, o fluxo fica preservado atrás do bloqueio. O desbloqueio local usa biometria ou credencial do aparelho.
- Um lançamento e sua linha de fila são gravados na mesma transação. O app calcula saldo, fatura, gastos, parcelas e conversão localmente. Uma compra no cartão não baixa o caixa. O pagamento baixa o caixa sem repetir a despesa. Vouchers ficam no histórico.
- Valores monetários são inteiros em centavos. O câmbio é fixado a seis casas e convertido com arredondamento em inteiros. O rateio de parcelas conserva o total.
- Contas são identificadas por chaves estáveis. O nome exibido pode mudar sem alterar referências de lançamentos ou de deduplicação. Bancos usados pelo esquema anterior mantêm seus identificadores. A migração é aditiva e preserva a fila existente.
- Centros de custo também têm identificadores estáveis. Renomear atualiza o nome exibido. Remover oculta o centro para novos lançamentos e preserva a referência no histórico. Alterações ficam no diário cifrado e são sincronizadas por revisão. Se remoções feitas em aparelhos diferentes esgotarem a lista, o centro inicial Pessoal fica disponível com seu último nome salvo.
- A data-base do saldo inicial representa o início do dia. Consultas a partir dessa data usam o saldo inicial e movimentos posteriores ou do próprio dia. Consultas anteriores mostram o fluxo conhecido até o período. Ajustes ficam no histórico e afetam o caixa. Os indicadores de entradas e gastos consideram os lançamentos da categoria correspondente.

## Importação local

O seletor nativo lê o arquivo em memória com limites aplicados antes e durante a leitura. A extração é local e o limite é de 3.000 lançamentos. Os parsers trabalham fora da interface. Fórmulas, links e ações do documento ficam fora do fluxo de execução. A prévia mostra todos os lançamentos e os totais antes da gravação em uma transação.

- **CSV**. UTF-8, ponto e vírgula ou vírgula, com Data, Descrição e Valor, ou Débito e Crédito. O cabeçalho aceita variações como Histórico e Data do lançamento. Os valores negativos representam saídas e os positivos, entradas. Se o separador for vírgula, use aspas em campos que também contêm vírgula. Escolha a conta antes de importar.
- **OFX**. Extrato de conta corrente em reais, uma conta por arquivo, com FITID. São aceitos OFX legado e OFX em XML. O leitor rejeita DTDs e declarações de entidades. Créditos de cartão precisam de um adaptador próprio.
- **XLSX**. Até 8 MB. Uma aba de extrato, com Data, Descrição ou Histórico, e Valor ou as colunas Débito e Crédito. Lê datas seriais do Excel. O leitor verifica o ZIP, limita a descompressão e bloqueia fórmulas nas colunas importadas, relacionamentos externos, macros e objetos incorporados.
- **PDF**. Até 10 MB e 64 páginas. Extrato em reais com texto selecionável e linhas de data, descrição e valor. PDFium é usado somente para extrair texto. O pré-filtro rejeita conteúdo ativo identificado na estrutura do arquivo. PDFs escaneados exigem OCR, que está fora da versão atual.
- CSV e OFX aceitam arquivos de até 2 MB. A identidade de linhas equivalentes é compartilhada entre CSV, XLSX e PDF. O OFX usa FITID. Revise a prévia quando o mesmo movimento já tiver sido registrado à mão ou aparecer com outra descrição.

A fatura Itaú exige um adaptador próprio para reconciliar compras, adiantamentos e pagamentos. Os perfis atuais importam extratos de conta, em reais.

### Avaliação de IA no aparelho

Para PDFs escaneados e fotos, a primeira etapa proposta é OCR local com ML Kit Text Recognition no Android e Vision no iPhone. O OCR deve devolver o texto por linha e sua posição na página. O importador usa essas posições para distinguir os valores das transações da coluna de saldo, aplica as validações de data e sinal e abre a prévia. O modelo latino do ML Kit pode vir no APK. [ML Kit Text Recognition](https://developers.google.com/ml-kit/vision/text-recognition/v2/android) · [Apple Vision](https://developer.apple.com/documentation/vision/recognizing-text-in-images)

Para layouts que exigem interpretação, o Gemini Nano via AICore pode sugerir a correspondência das colunas e categorias. O Google lista o Galaxy Z Fold8 Ultra para acesso direto ao modelo. Confira `checkStatus()` e a variante disponível no aparelho antes de habilitar essa opção. A disponibilidade depende do sistema e do modelo instalado. [Dispositivos compatíveis](https://developers.google.com/ml-kit/genai) · [Disponibilidade do modelo](https://developers.google.com/ml-kit/genai/prompt/android/select-model)

Os parsers atuais são a primeira opção para CSV, OFX, XLSX e PDF com texto. Qualquer saída de OCR ou do modelo entra como sugestão vinculada à linha de origem, com valores e datas verificáveis. Confira entradas, saídas e saldo informado pelo banco quando o extrato permitir reconciliação. Trate o texto do documento como dados e grave somente os registros confirmados. O processamento proposto é local.

## Sincronização cifrada

O servidor autentica a passkey com WebAuthn, verifica o usuário e emite uma sessão curta. O aplicativo gera ou recebe uma chave de recuperação de 256 bits. Essa chave permanece no cofre local e deve ser guardada separadamente. É usada no aparelho para cifrar e verificar cada lançamento com AES-256-GCM. O servidor recebe um identificador, nonce e conteúdo cifrado. Uma confirmação repetida retorna a mesma sequência. A fila é baixada apenas após o servidor confirmar o lote.

Nesta versão a sincronização é iniciada pelo usuário e cobre lançamentos imutáveis, centros de custo e revisões de contas, inclusive saldo inicial e arquivamento. A leitura percorre lotes do diário para permitir a reconstrução em um aparelho vazio. Para cada conta prevalece a maior revisão. Se aparelhos editarem offline a mesma revisão, o identificador da operação desempata de forma consistente. As duas revisões ficam no diário. Atualize os aparelhos do cofre antes de sincronizar novos tipos de registro. Cada instância do servidor atende um titular. Edição e exclusão de lançamentos sincronizadas, cadastro de passkeys adicionais, revogação por aparelho, rotação de chave, exportação de backup portátil RSA-OAEP e automação em segundo plano são etapas posteriores. O SQLCipher usa AES, inclusive quando um futuro envelope de exportação utilizar RSA.

## Serviço e recuperação

O serviço Go usa SQLite em volume local e aceita somente envelopes sob sessão WebAuthn. A imagem roda sem root. O Compose serve para teste local, com a porta limitada a loopback. Em `srv01`, conectar ao Traefik com TLS e sem publicar a porta do contêiner diretamente. Definir a associação dos apps apenas com as identidades de assinatura verificadas.

A stack de Swarm, a checagem do endpoint e a ativação inicial estão no [guia de implantação do srv01](implantacao-srv01.md).

| Variável | Uso |
|---|---|
| `FIN_DB` | Caminho absoluto do SQLite, por padrão `/data/relay.db`. |
| `FIN_ENROLL_TOKEN_FILE` | Arquivo montado como segredo. Deve conter 32 bytes aleatórios codificados em base64url sem preenchimento. Necessário apenas para cadastrar a primeira passkey. |
| `FIN_ANDROID_CERT_HASH` | SHA-256 dos certificados de assinatura Android verificados, em base64url sem preenchimento e separados por vírgulas quando houver mais de um. Configura as origens WebAuthn e as associações do pacote Android. |
| `FIN_ANDROID_PACKAGE_NAME` | Pacote associado a esse certificado. Aceita `br.com.mypeer.financas` por padrão, ou `br.com.mypeer.financas.preview` para o APK de teste já instalado. |
| `FIN_APPLE_TEAM_ID` | Team ID Apple autorizado a assinar `br.com.mypeer.financas`. Habilita `/.well-known/apple-app-site-association`. |

O binário aceita `backup /caminho/absoluto/novo.db` e gera um snapshot consistente. O conteúdo dos lançamentos permanece cifrado. O snapshot contém metadados de autenticação, por isso a cópia para `srv02` deve usar criptografia adicional no transporte e no armazenamento. Promover `srv02` somente com `srv01` fora da escrita e o snapshot restaurado em volume próprio. O failover e a retenção ainda precisam ser configurados nos servidores. Dados que só existirem no aparelho ou que chegaram depois do snapshot restaurado precisam de reconciliação.

## Antes de usar com dados reais

1. Verificar SQLCipher, chave, WAL e exclusão dos backups do sistema em Android e iPhone reais.
2. Testar cadastro da passkey, retomada da sessão, abertura em modo avião, repetição de envio após interrupção e restauração com a chave de recuperação.
3. Restaurar um snapshot em volume separado no `srv02` e conferir o histórico de outro aparelho.
4. Revisar assinaturas, domínio HTTPS, rejeição de arquivos malformados e implantação atrás do Traefik.
