#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
LAUNCH_DIR=$(pwd)
CONTAINER_SHELL="${SHELL:-/bin/bash}"
SHELL_BASENAME=$(basename -- "${CONTAINER_SHELL}")
export SETUP_CLIENT_LAUNCH_DIR="${LAUNCH_DIR}"

if [ "${SHELL_BASENAME}" = "bash" ]; then
	CONTAINER_SHELL_CMD="exec ${CONTAINER_SHELL} --noprofile --norc -i"
else
	CONTAINER_SHELL_CMD="exec ${CONTAINER_SHELL} -i"
fi

shifter --image=beojan/mpicuda9-2:latest --module=cvmfs,gpu \
	/bin/sh -c ". \"${SCRIPT_DIR}/setup_client_for_local_server_env.sh\" && ${CONTAINER_SHELL_CMD}"

cd "${LAUNCH_DIR}"
