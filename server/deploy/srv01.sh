#!/usr/bin/env bash
set -euo pipefail

fail() {
  printf '%s\n' "$1" >&2
  exit 1
}

android_links_ready() {
  [[ -n "${FIN_ANDROID_CERT_HASH:-}" ]] || return 0
  curl --silent --fail --max-time 4 https://fin.mypeer.com.br/.well-known/assetlinks.json |
    python3 -c '
import base64
import json
import sys

try:
    statements = json.load(sys.stdin)
    expected = {
        base64.b64decode(item.strip() + "=", altchars=b"-_", validate=True).hex(":").upper()
        for item in sys.argv[2].split(",")
    }
    found = set()
    for statement in statements:
        target = statement["target"]
        if (target["namespace"] == "android_app"
                and target["package_name"] == sys.argv[1]
                and "delegate_permission/common.get_login_creds" in statement["relation"]):
            found.update(target["sha256_cert_fingerprints"])
    sys.exit(0 if expected == found else 1)
except (KeyError, TypeError, ValueError):
    pass
sys.exit(1)
' "${FIN_ANDROID_PACKAGE_NAME:-br.com.mypeer.financas}" "$FIN_ANDROID_CERT_HASH"
}

case "${1:-}" in
  "") ;;
  --enroll) ;;
  *) fail 'Uso: bash server/deploy/srv01.sh [--enroll]' ;;
esac
[[ $# -le 1 ]] || fail 'Informe somente a opção --enroll, se necessário.'

repo=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
cd "$repo"
[[ -z "$(git status --porcelain -- server)" ]] || fail 'Use uma revisão Git limpa do servidor.'

expected_node=${FIN_SWARM_NODE:-srv01}
node=$(docker node inspect self --format '{{.Description.Hostname}}')
[[ "$node" == "$expected_node" || "${node%%.*}" == "$expected_node" ]] ||
  fail "O manager conectado é $node. O destino esperado é $expected_node."
export FIN_SWARM_NODE="$node"

export FIN_TRAEFIK_NETWORK=${FIN_TRAEFIK_NETWORK:-network_swarm_public}
network_type=$(docker network inspect "$FIN_TRAEFIK_NETWORK" --format '{{.Scope}} {{.Driver}}')
[[ "$network_type" == 'swarm overlay' ]] || fail 'A rede do Traefik deve ser uma overlay do Swarm.'

service_ids=$(docker service ls -q)
if [[ -n "$service_ids" ]]; then
  mapfile -t services <<< "$service_ids"
  docker service inspect --format '{{printf "%s\t" .Spec.Name}}{{json .Spec.Labels}}' "${services[@]}" |
    python3 -c '
import json
import re
import sys

domain = re.compile(r"(?<![\w.-])fin\.mypeer\.com\.br(?![\w.-])", re.IGNORECASE)
for line in sys.stdin:
    name, labels = line.rstrip("\n").split("\t", 1)
    if name == "mypeer-fin_sync":
        continue
    for key, rule in (json.loads(labels) or {}).items():
        if key.startswith("traefik.http.routers.") and key.endswith(".rule") and domain.search(rule):
            sys.exit(f"O serviço {name} já declara uma rota para fin.mypeer.com.br. Confira a rota existente.")
'
fi

export FIN_SYNC_IMAGE="mypeer-fin-sync:$(git rev-parse --short=12 HEAD)"
files=(--compose-file server/deploy/swarm.yaml)
if [[ "${1:-}" == --enroll ]]; then
  docker secret inspect "${FIN_ENROLL_SECRET_NAME:-mypeer-fin-enroll}" >/dev/null
  files+=(--compose-file server/deploy/enrollment.yaml)
fi
docker stack config "${files[@]}" >/dev/null
docker build --tag "$FIN_SYNC_IMAGE" server
docker stack deploy --detach=false --resolve-image never "${files[@]}" mypeer-fin

for _ in {1..18}; do
  if health=$(curl --silent --fail --max-time 4 https://fin.mypeer.com.br/healthz) &&
    [[ "$health" == '{"status":"ok"}' ]] && android_links_ready; then
    printf 'MyPeer Finanças disponível em https://fin.mypeer.com.br/healthz\n'
    exit 0
  fi
  sleep 3
done
docker stack services mypeer-fin
fail 'A stack foi enviada ao Swarm. O endpoint de saúde ou a associação Android ainda não corresponde ao esperado.'
