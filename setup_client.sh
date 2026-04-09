#!/bin/sh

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

. /global/cfs/cdirs/atlas/scripts/setupATLAS.sh

setupATLAS -c el9 \
	-m "${SCRIPT_DIR}:/workspace" \
	-m "${LAUNCH_DIR}:/workdir" \
	--pwd /workdir \
	-r ". /workspace/setup_client_env.sh && ${CONTAINER_SHELL_CMD}" \
	"$@"

cd "${LAUNCH_DIR}"