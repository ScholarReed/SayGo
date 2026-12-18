#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
directory="Sources/SayGoCore/Models"
file="${directory}/ggml-base-q5_1.bin"
revision="5359861c739e955e79d9a303bcbc70fb988958b1"
hash="422f1ae452ade6f30a004d7e5c6a43195e4433bc370bf23fac9cc591f01a8898"
mkdir -p "${directory}" .artifacts
if [[ -f "${file}" ]] && printf '%s  %s\n' "${hash}" "${file}" | shasum -a 256 -c -; then
    exit 0
fi
stage="$(mktemp .artifacts/whisper.XXXXXXXX)"
trap 'rm -f -- "${stage}"' EXIT
if [[ -n "${SAYGO_MODEL_FILE:-}" ]]; then
    cp "${SAYGO_MODEL_FILE}" "${stage}"
else
    curl --fail --location --proto '=https' --proto-redir '=https' --retry 2 --max-time 600 \
        "https://huggingface.co/ggerganov/whisper.cpp/resolve/${revision}/ggml-base-q5_1.bin" --output "${stage}"
fi
printf '%s  %s\n' "${hash}" "${stage}" | shasum -a 256 -c -
mv "${stage}" "${file}"
