#!/bin/sh

set -e

export PATH=/cvmfs/sft.cern.ch/lcg/contrib/ninja/1.11.1/Linux-x86_64/bin:$PATH
. /global/cfs/cdirs/atlas/scripts/setupATLAS.sh
setupATLAS
asetup Athena,25.0.47,here

if [ -n "${SETUP_CLIENT_LAUNCH_DIR:-}" ] && [ -d "${SETUP_CLIENT_LAUNCH_DIR}" ]; then
	cd "${SETUP_CLIENT_LAUNCH_DIR}"
fi