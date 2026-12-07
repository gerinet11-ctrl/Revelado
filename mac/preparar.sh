#!/bin/bash
# Prepara la app de Mac: copia la página (la misma que usa el iPhone) y genera el proyecto de Xcode.
set -euo pipefail
cd "$(dirname "$0")"
rm -rf web && mkdir -p web
cp ../index.html ../manifest.webmanifest web/
cp -R ../fonts ../logo web/
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate --spec project.yml
