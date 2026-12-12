# Arquitetura

O app Flutter roda em Android e iPhone. A conta de sincronização usa o RP ID `fin.mypeer.com.br`. O app pode ser inicializado, desbloqueado e usado sem servidor.

## Cofre no aparelho

- O banco usa SQLCipher e uma chave aleatória de 256 bits por instalação. O app verifica a disponibilidade do SQLCipher ao abrir o banco. O arquivo e o WAL estão no diretório privado, excluído dos backups automáticos do sistema.
- O Android usa armazenamento de chave associado à autenticação por operação. O iOS usa a classe do Keychain que exige código do aparelho e uma política de presença. O app mascara a interface ao sair do primeiro plano. A coleta de um arquivo e o prompt de passkey são fluxos do sistema iniciados pelo usuário.
- Um lançamento e sua linha de fila são gravados na mesma transação. O app calcula saldo, fatura, gastos, parcelas e conversão localmente. Uma compra no cartão não baixa o caixa. O pagamento baixa o caixa sem repetir a despesa. Vouchers ficam no histórico.
- Valores monetários são inteiros em centavos. O câmbio é fixado a seis casas e convertido com arredondamento em inteiros. O rateio de parcelas conserva o total.
- Contas são identificadas por chaves estáveis. O nome exibido pode mudar sem alterar referências de lançamentos ou de deduplicação. Bancos usados pelo esquema anterior mantêm seus identificadores. A migração é aditiva e preserva a fila existente.
- A data-base do saldo inicial representa o início do dia. Consultas a partir dessa data usam o saldo inicial e movimentos posteriores ou do próprio dia. Consultas anteriores mostram o fluxo conhecido até o período. Ajustes ficam no histórico e afetam o caixa. Os indicadores de entradas e gastos consideram os lançamentos da categoria correspondente.

## Importação local

O seletor nativo entrega o arquivo escolhido. O parser valida o formato e o conteúdo em uma tarefa separada, com limite de 2 MB e 3.000 linhas. Esta separação evita bloquear a interface; ela não é uma barreira de isolamento de segurança do sistema operacional. O parser não executa fórmulas, não acessa a rede e não escreve no banco. O lote é mostrado para revisão e gravado em uma transação após confirmação.

- **CSV**. UTF-8, cabeçalho `data;valor;descricao`, datas DD/MM/AAAA ou AAAA-MM-DD, valores negativos para saída e positivos para entrada. Escolha a conta antes de importar. Este é um perfil de extrato em reais, não um importador genérico de qualquer layout bancário.
- **OFX**. Extrato de conta corrente em reais, uma conta por arquivo, com FITID. São aceitos OFX legado e OFX em XML. O leitor rejeita DTDs e declarações de entidades. Créditos de cartão precisam de um adaptador próprio.
- O mesmo registro não é reaplicado ao reimportar o mesmo formato. Se o mesmo movimento vier em dois formatos diferentes ou já tiver sido cadastrado à mão, revise a prévia antes de confirmar.

**Pendência**. Importação direta de XLSX e do formato da fatura Itaú. A futura implementação terá leitura limitada de ZIP/XML, fórmulas ignoradas fora das áreas de dados, verificação de conteúdo ativo e reconciliação entre compras, adiantamentos e pagamentos da fatura. Nenhum arquivo pessoal faz parte do repositório.

## Sincronização cifrada

O servidor autentica a passkey com WebAuthn, verifica o usuário e emite uma sessão curta. O aplicativo gera ou recebe uma chave de recuperação de 256 bits. Essa chave permanece no cofre local e deve ser guardada separadamente. É usada no aparelho para cifrar e verificar cada lançamento com AES-256-GCM. O servidor recebe um identificador, nonce e conteúdo cifrado. Uma confirmação repetida retorna a mesma sequência. A fila é baixada apenas após o servidor confirmar o lote.

Nesta versão a sincronização é iniciada pelo usuário e cobre lançamentos imutáveis e revisões de contas, inclusive saldo inicial e arquivamento. A leitura percorre lotes do diário para permitir a reconstrução em um aparelho vazio. Para cada conta prevalece a maior revisão. Se aparelhos editarem offline a mesma revisão, o identificador da operação desempata de forma consistente. As duas revisões ficam no diário. Atualize os aparelhos do cofre antes de sincronizar, pois versões anteriores leem apenas lançamentos. Cada instância do servidor atende um titular. Edição e exclusão de lançamentos sincronizadas, cadastro de passkeys adicionais, revogação por aparelho, rotação de chave, exportação de backup portátil RSA-OAEP e automação em segundo plano são etapas posteriores. O SQLCipher usa AES, inclusive quando um futuro envelope de exportação utilizar RSA.

## Serviço e recuperação

O serviço Go usa SQLite em volume local e aceita somente envelopes sob sessão WebAuthn. A imagem roda sem root. O Compose serve para teste local, com a porta limitada a loopback. Em `srv01`, conectar ao Traefik com TLS e sem publicar a porta do contêiner diretamente. Definir a associação dos apps apenas com as identidades de assinatura verificadas.

| Variável | Uso |
|---|---|
| `FIN_DB` | Caminho absoluto do SQLite, por padrão `/data/relay.db`. |
| `FIN_ENROLL_TOKEN_FILE` | Arquivo montado como segredo. Deve conter 32 bytes aleatórios codificados em base64url sem preenchimento. Necessário apenas para cadastrar a primeira passkey. |
| `FIN_ANDROID_CERT_HASH` | SHA-256 do certificado de assinatura Android em base64url sem preenchimento. Valida a origem WebAuthn Android e habilita `/.well-known/assetlinks.json`. |
| `FIN_APPLE_TEAM_ID` | Team ID Apple autorizado a assinar `br.com.mypeer.financas`. Habilita `/.well-known/apple-app-site-association`. |

O binário aceita `backup /caminho/absoluto/novo.db` e gera um snapshot consistente. O conteúdo dos lançamentos permanece cifrado. O snapshot contém metadados de autenticação, por isso a cópia para `srv02` deve usar criptografia adicional no transporte e no armazenamento. Promover `srv02` somente com `srv01` fora da escrita e o snapshot restaurado em volume próprio. O failover e a retenção ainda precisam ser configurados nos servidores. Dados que só existirem no aparelho ou que chegaram depois do snapshot restaurado precisam de reconciliação.

## Antes de usar com dados reais

1. Verificar SQLCipher, chave, WAL e exclusão dos backups do sistema em Android e iPhone reais.
2. Testar cadastro da passkey, retomada da sessão, abertura em modo avião, repetição de envio após interrupção e restauração com a chave de recuperação.
3. Restaurar um snapshot em volume separado no `srv02` e conferir o histórico de outro aparelho.
4. Revisar assinaturas, domínio HTTPS, rejeição de arquivos malformados e implantação atrás do Traefik.
