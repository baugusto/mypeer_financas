#!/usr/bin/env bash
set +x
set -euo pipefail
umask 077

repo=baugusto/mypeer_financas
key_alias=mypeer-financas
key_dir="${FIN_ANDROID_SIGNING_DIR:-$HOME/.config/mypeer-financas}"
keystore="$key_dir/android-distribuicao.p12"
secret_names=(
    FIN_ANDROID_KEYSTORE_BASE64
    FIN_ANDROID_STORE_PASSWORD
    FIN_ANDROID_KEY_ALIAS
    FIN_ANDROID_KEY_PASSWORD
)

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

for tool in gh openssl; do
    command -v "$tool" >/dev/null || fail "Instale $tool antes de configurar a assinatura."
done
gh auth status --hostname github.com || fail 'Autentique o GitHub CLI com gh auth login.'

variables=$(gh variable list --repo "$repo" --json name,value \
    --jq '.[] | select(.name == "FIN_ANDROID_CERT_SHA256") | .value')
pinned=$(printf '%s' "$variables" | tr -d ':' | tr '[:upper:]' '[:lower:]')
secrets=$(gh secret list --repo "$repo" --json name --jq '.[].name')
secret_exists() {
    printf '%s\n' "$secrets" | grep -Fxq "$1"
}

configured=true
for name in "${secret_names[@]}"; do
    if ! secret_exists "$name"; then configured=false; fi
done
if [[ -n "$pinned" && ! "$pinned" =~ ^[0-9a-f]{64}$ ]]; then
    fail 'FIN_ANDROID_CERT_SHA256 está inválido no GitHub. Confira o certificado existente.'
fi
if [[ -n "$pinned" && "$configured" == true ]]; then
    gh workflow run verify.yml --repo "$repo" --ref main
    exit 0
fi

if [[ -z "$pinned" ]]; then
    for name in "${secret_names[@]}"; do
        if secret_exists "$name"; then
            fail 'Há segredos de distribuição sem certificado registrado. Recupere o SHA-256 da chave existente antes de configurar.'
        fi
    done
elif [[ ! -f "$keystore" ]]; then
    fail "Recupere a chave de distribuição existente em $keystore para concluir a configuração."
fi

mkdir -p "$key_dir"
read -r -s -p 'Senha da chave de distribuição: ' FIN_ANDROID_STORE_PASSWORD
printf '\n'
[[ -n "$FIN_ANDROID_STORE_PASSWORD" ]] || fail 'Informe uma senha para a chave.'
export FIN_ANDROID_STORE_PASSWORD

if [[ ! -e "$keystore" ]]; then
    read -r -s -p 'Confirme a senha da nova chave: ' confirmation
    printf '\n'
    [[ "$confirmation" == "$FIN_ANDROID_STORE_PASSWORD" ]] || fail 'As senhas precisam coincidir.'
    unset confirmation
    temp_key_dir=$(mktemp -d "$key_dir/.assinatura.XXXXXX")
    trap 'rm -rf -- "$temp_key_dir"' EXIT
    openssl req -new -x509 -newkey rsa:4096 -sha256 -days 10000 \
        -config /dev/null -subj '/CN=MyPeer Financas' \
        -keyout "$temp_key_dir/key.pem" -out "$temp_key_dir/cert.pem" \
        -passout env:FIN_ANDROID_STORE_PASSWORD
    openssl pkcs12 -export -name "$key_alias" \
        -inkey "$temp_key_dir/key.pem" -in "$temp_key_dir/cert.pem" \
        -passin env:FIN_ANDROID_STORE_PASSWORD -passout env:FIN_ANDROID_STORE_PASSWORD \
        -keypbe AES-256-CBC -certpbe AES-256-CBC -macalg SHA256 \
        -out "$temp_key_dir/android.p12"
    # O temporário e o destino ficam no mesmo diretório de assinatura.
    # A renomeação sem sobrescrita também funciona onde hard links são restritos.
    if ! mv -n -- "$temp_key_dir/android.p12" "$keystore" ||
        [[ -e "$temp_key_dir/android.p12" ]]; then
        if [[ -e "$keystore" || -L "$keystore" ]]; then
            fail 'Já existe uma chave. Execute novamente para reutilizá-la.'
        fi
        fail "Não foi possível guardar a chave de distribuição em $keystore."
    fi
fi

certificate=$(openssl pkcs12 -in "$keystore" -clcerts -nokeys \
    -passin env:FIN_ANDROID_STORE_PASSWORD) || fail 'Confira a senha da chave de distribuição.'
if [[ $(printf '%s\n' "$certificate" | grep -cFx -- '-----BEGIN CERTIFICATE-----') != 1 ]] ||
    ! printf '%s\n' "$certificate" | grep -Eq "^[[:space:]]*friendlyName: $key_alias$"; then
    fail "A chave de distribuição deve conter um único certificado com o alias $key_alias."
fi
fingerprint=$(printf '%s\n' "$certificate" | openssl x509 -outform DER |
    openssl dgst -sha256 | awk '{print $NF}')
[[ "$fingerprint" =~ ^[0-9a-f]{64}$ ]] || fail 'Não foi possível ler o certificado.'
if [[ -n "$pinned" && "$fingerprint" != "$pinned" ]]; then
    fail 'O certificado da chave local difere da assinatura de distribuição no GitHub.'
fi

if [[ -z "$pinned" ]]; then
    gh api --method POST "repos/$repo/actions/variables" --silent \
        -f name=FIN_ANDROID_CERT_SHA256 -f value="$fingerprint"
fi
if ! secret_exists FIN_ANDROID_KEYSTORE_BASE64; then
    openssl base64 -A -in "$keystore" | gh secret set FIN_ANDROID_KEYSTORE_BASE64 --repo "$repo"
fi
if ! secret_exists FIN_ANDROID_KEY_ALIAS; then
    printf '%s' "$key_alias" | gh secret set FIN_ANDROID_KEY_ALIAS --repo "$repo"
fi
for name in FIN_ANDROID_STORE_PASSWORD FIN_ANDROID_KEY_PASSWORD; do
    if ! secret_exists "$name"; then
        printf '%s' "$FIN_ANDROID_STORE_PASSWORD" | gh secret set "$name" --repo "$repo"
    fi
done
unset FIN_ANDROID_STORE_PASSWORD

printf 'Chave de distribuição guardada em %s. Preserve uma cópia segura da chave e da senha.\n' "$keystore"
gh workflow run verify.yml --repo "$repo" --ref main
