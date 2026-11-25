#!/usr/bin/env bash
# A script by vlk to keep my ollama configs with the executable
set -Eeuo pipefail
IFS=$'\n\t'

export XDG_DATA_HOME="${XDG_DATA_HOME:="$HOME/.local/share"}"

# These vars are deprecated in newer ollama versions, kept for configuring other stuff
export OLLAMA_HOME="${OLLAMA_HOME:-"$XDG_DATA_HOME/ollama"}"
export OLLAMA_ORIGIN="${OLLAMA_ORIGIN:-'*'}"

export OLLAMA_MODELS="${OLLAMA_MODELS:-"$OLLAMA_HOME/models"}"
# I don't really know why this variable is required
export OLLAMA_ORIGINS="${OLLAMA_ORIGINS:-"$OLLAMA_ORIGIN"}"
# New default is 1
export OLLAMA_FLASH_ATTENTION="${OLLAMA_FLASH_ATTENTION:-1}"
# I think ollama doesn't read this anymore?
export OLLAMA_MMAP="${OLLAMA_MMAP:-1}"
# Recommended: Serve to LAN, the firewall is in charge of who sees what
export OLLAMA_HOST="${OLLAMA_HOST:-'0.0.0.0:11434'}"
# Default context length is 4096! Ridiculous!!
export OLLAMA_CONTEXT_LENGTH="${OLLAMA_CONTEXT_LENGTH:-256000}"

# use fd 3 so we don't clobber stdin
while IFS= read -r exe <&3; do
	if [[ $exe -ef "${BASH_SOURCE[0]}" ]]; then
		continue
	fi

	exec "$exe" "$@" 3<&-
done 3< <(type -aP ollama)

# shellcheck disable=SC2016
printf '%s\n' \
	'Failed to find real ollama executable, are you sure its in the $PATH?' \
	"PATH=${PATH@Q}" \
	>&2

exit 127
