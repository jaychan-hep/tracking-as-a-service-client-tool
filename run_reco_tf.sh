#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MAX_EVENTS="${MAX_EVENTS:-5000}"
RDO_LIST_FILE="${RDO_LIST_FILE:-${SCRIPT_DIR}/rdo_files.txt}"

if [ -z "${1:-}" ]; then
  echo "Usage: sh run_reco_tf.sh [TRITON_URL] [TRITON_PORT]"
  exit 1
fi

if [ ! -f "${RDO_LIST_FILE}" ]; then
  echo "RDO file list not found: ${RDO_LIST_FILE}"
  exit 1
fi

# Read RDO files from file and create comma-separated list.
RDO_FILENAME=$(tr '\n' ',' < "${RDO_LIST_FILE}" | sed 's/,$//')

TRITON_MODEL_NAME='DoubleMetricLearning'
TRITON_URL="$1"
TRITON_PORT="${2:-8001}"
AOD_OUTFILE="${AOD_OUTFILE:-AOD.root}"

Reco_tf.py --CA 'all:True' \
  --autoConfiguration 'everything' \
  --conditionsTag 'all:OFLCOND-MC15c-SDR-14-05' \
  --geometryVersion 'all:ATLAS-P2-RUN4-03-00-00' \
  --multithreaded 'True' \
  --steering 'doRAWtoALL' \
  --digiSteeringConf 'StandardInTimeOnlyTruth' \
  --postInclude 'all:PyJobTransforms.UseFrontier' \
  --preExec "all:flags.ITk.doEndcapEtaNeighbour=True; flags.Tracking.ITkGNNPass.minClusters = [7,7,7]; flags.Tracking.ITkGNNPass.maxHoles = [4,4,2]; flags.Tracking.GNN.Triton.model = \"$TRITON_MODEL_NAME\"; flags.Tracking.GNN.Triton.url = \"$TRITON_URL\"; flags.Tracking.GNN.Triton.port = ${TRITON_PORT}" \
  --preInclude 'all:Campaigns.PhaseIIPileUp200' 'InDetConfig.ConfigurationHelpers.OnlyTrackingPreInclude' 'InDetGNNTracking.InDetGNNTrackingFlags.gnnTritonValidation' \
  --inputRDOFile="${RDO_FILENAME}" \
  --outputAODFile="${AOD_OUTFILE}" --athenaopts='--loglevel=INFO' --maxEvents "${MAX_EVENTS}"