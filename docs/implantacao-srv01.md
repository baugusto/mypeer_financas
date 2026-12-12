# Sincronização no srv01

O `srv01` roda uma réplica do serviço de sincronização no Swarm. O Traefik atende `fin.mypeer.com.br` com TLS e encaminha para a porta interna 8080. O SQLite fica no volume `mypeer-fin_sync_private`, no `srv01`.

## Publicar o serviço

Use o terminal do MacBook com o acesso SSH existente.

```sh
ssh baugusto@srv01
```

No servidor, use um checkout dedicado e execute o deploy a partir da raiz.

```sh
fin_deploy_dir="$HOME/mypeer-financas-deploy"
if [ ! -d "$fin_deploy_dir/.git" ]; then
  git clone https://github.com/baugusto/mypeer_financas.git "$fin_deploy_dir"
fi
cd "$fin_deploy_dir" &&
  git fetch https://github.com/baugusto/mypeer_financas.git main &&
  git merge --ff-only FETCH_HEAD &&
  bash server/deploy/srv01.sh
```

O script verifica o manager, a rede overlay e as regras do Traefik para o domínio. Ele cria uma imagem marcada com o commit e publica a stack `mypeer-fin`. Por padrão, usa a rede `network_swarm_public`, o entrypoint `websecure` e o resolver `letsencryptresolver`. Se os nomes estiverem diferentes na configuração atual do Traefik, informe `FIN_TRAEFIK_NETWORK`, `FIN_TRAEFIK_ENTRYPOINT` e `FIN_TRAEFIK_CERTRESOLVER` ao executar o script.

O ponto de verificação público deve responder `{"status":"ok"}`.

```sh
curl -fsS https://fin.mypeer.com.br/healthz
```

Se o serviço estiver em execução e o HTTPS falhar, confira o encaminhamento do gateway, o certificado e a rota no Traefik.

```sh
docker stack services mypeer-fin
docker service ps mypeer-fin_sync
docker service logs --tail 30 mypeer-fin_sync
```

## Associar o Android e ativar a primeira passkey

Identifique o pacote e o SHA-256 do certificado do **APK instalado no Galaxy** antes de mudar de versão. O pacote de distribuição é `br.com.mypeer.financas`. O **MyPeer Finanças Teste** usa `br.com.mypeer.financas.preview`. Se o cofre já está na prévia, use a identidade dessa instalação e preserve o aplicativo até validar uma restauração.

Configure `FIN_ANDROID_PACKAGE_NAME` e `FIN_ANDROID_CERT_HASH`. Cada hash contém os 32 bytes do SHA-256 codificados em Base64URL sem preenchimento. Use o certificado que assina o APK, disponível em `apksigner verify --print-certs`. Para associar mais de um certificado verificado do mesmo pacote durante uma migração, informe os hashes separados por vírgulas. O script aguarda a convergência do Swarm e confirma que o pacote publica todas as impressões digitais esperadas em `/.well-known/assetlinks.json`.

Crie um código inicial aleatório e guarde-o em um local privado até concluir o cadastro. O arquivo deve conter 32 bytes aleatórios codificados em Base64URL sem preenchimento. Cadastre o arquivo como segredo `mypeer-fin-enroll` no Swarm. Em seguida, com as variáveis de identidade do APK configuradas, execute.

```sh
bash server/deploy/srv01.sh --enroll
```

No Galaxy, toque no ícone de sincronização. No assistente, crie ou informe a chave de recuperação e avance. Informe o código de ativação, avance e toque em **Criar passkey**. Confirme no gerenciador de passkeys e toque em **Concluir** após a sincronização. A fila local deve chegar a zero. Nas próximas vezes, toque no ícone de sincronização e confirme sua passkey quando solicitado. Após o cadastro, execute a implantação base novamente com as mesmas variáveis de Android para retirar o segredo do serviço.

### Diagnosticar o cadastro

Após uma tentativa de cadastro no celular, consulte as etapas registradas no serviço.

```sh
docker service logs --since 5m mypeer-fin_sync 2>&1 | grep 'passkey enrollment:'
```

| Última etapa | Resultado |
| --- | --- |
| `challenge issued` | O serviço gerou o desafio e aguarda a confirmação do app. |
| `verification received` | O serviço recebeu a confirmação e iniciou a validação. |
| `challenge unavailable` | O desafio expirou ou o serviço reiniciou durante a tentativa. |
| `malformed credential` ou `verification rejected` | A resposta chegou e falhou na validação. |
| `credential saved` | O cadastro terminou. Uma próxima tentativa deve usar a passkey cadastrada. |

Esses registros exibem somente etapas e categorias de erro. Preserve a instalação que contém o cofre até validar a sincronização e a recuperação.

## Recuperação

A instância atende um titular. Gere um snapshot consistente no `srv01`, transfira a cópia cifrada para o `srv02` e valide a restauração em um volume separado. A recuperação em outro aparelho exige a chave de recuperação e acesso à passkey cadastrada. [Arquitetura e comando de backup](arquitetura.md#serviço-e-recuperação)

No aparelho novo, abra a sincronização e selecione **Já tenho uma chave**. Informe a chave guardada, avance, selecione **Usar passkey existente** e confirme no gerenciador ao tocar em **Sincronizar**.
