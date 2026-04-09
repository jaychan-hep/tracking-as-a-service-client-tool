#!/bin/sh

set -eu

IDPVM_MAX_EVENTS="${IDPVM_MAX_EVENTS:-}"
IDPVM_INPUT_FILES="${IDPVM_INPUT_FILES:-}"
IDPVM_OUTPUT_FILE="${IDPVM_OUTPUT_FILE:-IDPVM.root}"

if [ -z "${IDPVM_MAX_EVENTS}" ]; then
  echo "IDPVM_MAX_EVENTS must be set."
  exit 1
fi

if [ -z "${IDPVM_INPUT_FILES}" ]; then
  echo "IDPVM_INPUT_FILES must be set."
  exit 1
fi

case "${IDPVM_MAX_EVENTS}" in
  ''|*[!0-9]*)
    echo "IDPVM_MAX_EVENTS must be a positive integer."
    exit 1
    ;;
esac

if [ "${IDPVM_MAX_EVENTS}" -le 0 ]; then
  echo "IDPVM_MAX_EVENTS must be greater than zero."
  exit 1
fi

runIDPVM.py --maxEvents "${IDPVM_MAX_EVENTS}" \
  --filesInput "${IDPVM_INPUT_FILES}" \
  --outputFile "${IDPVM_OUTPUT_FILE}" \
  --truthMinPt 1000 \
  --HSFlag HardScatter \
  --doTruthToRecoNtuple \
  --doLoose \
  --doTightPrimary \
  --doHitLevelPlots \
  --OnlyTrackingPreInclude