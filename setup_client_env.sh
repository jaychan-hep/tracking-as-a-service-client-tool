#!/bin/sh

set -e

export PATH=/cvmfs/sft.cern.ch/lcg/contrib/ninja/1.11.1/Linux-x86_64/bin:$PATH
asetup Athena,25.0.38,here
export ATHENA_CORE_NUMBER="${ATHENA_CORE_NUMBER:-32}"

if [ -n "${SETUP_CLIENT_LAUNCH_DIR:-}" ] && [ -d "${SETUP_CLIENT_LAUNCH_DIR}" ]; then
	cd "${SETUP_CLIENT_LAUNCH_DIR}"
elif [ -d /workdir ]; then
	cd /workdir
fi
