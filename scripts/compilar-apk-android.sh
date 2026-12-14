#!/usr/bin/env bash
set -euo pipefail

: "${FIN_ANDROID_KEYSTORE_PATH:?Informe a chave de assinatura Android.}"
: "${FIN_ANDROID_STORE_PASSWORD:?Informe a senha da chave.}"
: "${FIN_ANDROID_KEY_ALIAS:?Informe o alias da chave.}"
: "${FIN_ANDROID_KEY_PASSWORD:?Informe a senha da chave privada.}"
: "${FIN_ANDROID_CERT_SHA256:?Informe o certificado SHA-256 de distribuição.}"
: "${ANDROID_HOME:?Configure o SDK Android.}"

script_dir=$(cd -- "$(dirname -- "$0")" && pwd)
cd "$script_dir/../app"

read -r version configured_build < <(sed -nE 's/^version: ([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)$/\1 \2/p' pubspec.yaml)
build=${1:-$configured_build}
if [[ ! "$build" =~ ^[1-9][0-9]*$ ]]; then
    echo 'Número de build Android inválido.' >&2
    exit 2
fi

linux_signer=$(find "$ANDROID_HOME/build-tools" -name apksigner -type f | sort -V | tail -1)
if [[ -z "$linux_signer" ]]; then
    echo 'Instale o Android SDK Build Tools.' >&2
    exit 1
fi
export PATH="$(dirname -- "$linux_signer"):$PATH"

flutter build apk --release --no-pub --build-name "$version" --build-number "$build"
bash "$script_dir/verificar-apk-android.sh" build/app/outputs/flutter-apk/app-release.apk \
    "$FIN_ANDROID_CERT_SHA256" "$version" "$build"
