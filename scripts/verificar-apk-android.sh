#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 4 ]]; then
    echo 'Uso: verificar-apk-android.sh APK CERTIFICADO_SHA256 VERSÃO BUILD' >&2
    exit 2
fi

apk=$1
expected=$(printf '%s' "$2" | tr -d ':' | tr '[:upper:]' '[:lower:]')
version=$3
build=$4

if [[ ! "$expected" =~ ^[0-9a-f]{64}$ || ! "$build" =~ ^[1-9][0-9]*$ ]]; then
    echo 'Informe um certificado SHA-256 e um número de build válidos.' >&2
    exit 2
fi

signing=$(apksigner verify --print-certs "$apk")
actual=$(printf '%s\n' "$signing" |
    awk '/^(Signer |V[0-9.]+ Signer).*certificate SHA-256 digest:/ {print $NF}' |
    tr -d ':' | tr '[:upper:]' '[:lower:]' | sort -u)
if [[ "$actual" != "$expected" ]]; then
    printf 'O APK deve conter somente o certificado de distribuição %s. Certificados lidos: %s\n' \
        "$expected" "${actual:-nenhum}" >&2
    exit 1
fi

metadata=$(aapt dump badging "$apk")
package=$(printf '%s\n' "$metadata" | awk '/^package:/ && !seen++ {print}')
if [[ "$package" != "package: name='br.com.mypeer.financas' versionCode='$build' versionName='$version'"* ]] ||
    [[ "$metadata" == *application-debuggable* ]]; then
    echo 'O pacote, a versão ou o modo de distribuição do APK está incorreto.' >&2
    exit 1
fi

printf 'APK validado · br.com.mypeer.financas · %s (%s)\n' "$version" "$build"
