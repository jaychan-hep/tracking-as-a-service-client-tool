#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SAMPLE_LIST_DIR="${SCRIPT_DIR}/sample_lists"
DEFAULT_RDO_LIST="${SAMPLE_LIST_DIR}/ttbar.txt"
SOURCE_RDO_LIST="${DEFAULT_RDO_LIST}"
EVENTS_PER_FILE="${EVENTS_PER_FILE:-100}"
PROGRESS_MODE="${PROGRESS_MODE:-auto}"
HEARTBEAT_INTERVAL="${HEARTBEAT_INTERVAL:-30}"
TAB_CHAR=$(printf '\t')
RUN_IDPVM="${RUN_IDPVM:-1}"
IDPVM_OUTPUT_FILE="${IDPVM_OUTPUT_FILE:-IDPVM.root}"
IDPVM_WORKDIR_NAME="${IDPVM_WORKDIR_NAME:-idpvm}"
IDPVM_ATHENA_CORES="${IDPVM_ATHENA_CORES:-}"

usage() {
  echo "Usage: sh run_parallel.sh TRITON_URL [TRITON_PORT] [MAX_EVENTS] [NUM_JOBS] [ATHENA_CORES_PER_JOB] [RDO_LIST_FILE]"
  echo "Example: sh run_parallel.sh triton-cluster-svc.ml4phys.com 443 10000 4 8 ./sample_lists/ttbar.txt"
  echo "Optional env: PROGRESS_MODE=auto|heartbeat|bar|eta|none"
  echo "Optional env: HEARTBEAT_INTERVAL=30"
  echo "Optional env: RUN_IDPVM=1|0 IDPVM_OUTPUT_FILE=IDPVM.root IDPVM_WORKDIR_NAME=idpvm IDPVM_ATHENA_CORES=<n>"
}

if [ -z "${1:-}" ]; then
  usage
  exit 1
fi

if ! command -v parallel >/dev/null 2>&1; then
  echo "GNU parallel is required but was not found in PATH."
  exit 1
fi

TRITON_URL="$1"
TRITON_PORT="${2:-8001}"
MAX_EVENTS="${3:-10000}"
NUM_JOBS="${4:-4}"
ATHENA_CORES_PER_JOB="${5:-8}"
SOURCE_RDO_LIST="${6:-${DEFAULT_RDO_LIST}}"

if [ -z "${IDPVM_ATHENA_CORES}" ]; then
  IDPVM_ATHENA_CORES="${ATHENA_CORES_PER_JOB}"
fi

case "${MAX_EVENTS}" in
  ''|*[!0-9]*)
    echo "MAX_EVENTS must be a positive integer."
    exit 1
    ;;
esac

case "${NUM_JOBS}" in
  ''|*[!0-9]*)
    echo "NUM_JOBS must be a positive integer."
    exit 1
    ;;
esac

case "${ATHENA_CORES_PER_JOB}" in
  ''|*[!0-9]*)
    echo "ATHENA_CORES_PER_JOB must be a positive integer."
    exit 1
    ;;
esac

case "${PROGRESS_MODE}" in
  auto|heartbeat|bar|eta|none)
    ;;
  *)
    echo "PROGRESS_MODE must be one of: auto, heartbeat, bar, eta, none."
    exit 1
    ;;
esac

case "${HEARTBEAT_INTERVAL}" in
  ''|*[!0-9]*)
    echo "HEARTBEAT_INTERVAL must be a positive integer."
    exit 1
    ;;
esac

case "${RUN_IDPVM}" in
  0|1)
    ;;
  *)
    echo "RUN_IDPVM must be 0 or 1."
    exit 1
    ;;
esac

case "${IDPVM_ATHENA_CORES}" in
  ''|*[!0-9]*)
    echo "IDPVM_ATHENA_CORES must be a positive integer."
    exit 1
    ;;
esac

if [ "${MAX_EVENTS}" -le 0 ] || [ "${NUM_JOBS}" -le 0 ] || [ "${ATHENA_CORES_PER_JOB}" -le 0 ] || [ "${HEARTBEAT_INTERVAL}" -le 0 ] || [ "${IDPVM_ATHENA_CORES}" -le 0 ]; then
  echo "MAX_EVENTS, NUM_JOBS, ATHENA_CORES_PER_JOB, HEARTBEAT_INTERVAL, and IDPVM_ATHENA_CORES must all be greater than zero."
  exit 1
fi

get_heartbeat_events_read() {
  heartbeat_file_path="$1"

  if [ ! -f "${heartbeat_file_path}" ]; then
    echo 0
    return 0
  fi

  awk 'match($0, /[0-9]+ events read so far/) {
    value = substr($0, RSTART, RLENGTH)
    sub(/ events read so far/, "", value)
    current = value
  }
  END {
    if (current != "") print current
    else print 0
  }' "${heartbeat_file_path}"
}

print_heartbeat_progress() {
  heartbeat_total=0
  heartbeat_seen=0
  finished_jobs=0

  for job_entry in "${RUN_ROOT}"/job_*; do
    if [ ! -d "${job_entry}" ]; then
      continue
    fi

    job_name=$(basename "${job_entry}")
    heartbeat_file="${job_entry}/eventLoopHeartBeat.txt"
    job_report="${job_entry}/jobReport.json"
    job_target=$(awk -F '\t' -v dir="${job_entry}" '$2 == dir { print $3; exit }' "${JOB_MANIFEST}")
    job_read=0

    if [ -f "${heartbeat_file}" ]; then
      heartbeat_seen=$((heartbeat_seen + 1))
      job_read=$(get_heartbeat_events_read "${heartbeat_file}")
    fi

    if [ -f "${job_report}" ]; then
      finished_jobs=$((finished_jobs + 1))
      if grep -q '"exitCode": 0' "${job_report}"; then
        job_read="${job_target}"
      fi
    fi

    if [ -n "${job_target}" ] && [ "${job_read}" -gt "${job_target}" ]; then
      job_read="${job_target}"
    fi

    heartbeat_total=$((heartbeat_total + job_read))
  done

  timestamp=$(date '+%H:%M:%S')
  echo "[${timestamp}] approx ${heartbeat_total}/${MAX_EVENTS} events read | heartbeats ${heartbeat_seen}/${actual_jobs} | finished ${finished_jobs}/${actual_jobs}"
}

print_job_summary() {
  echo "Job summary:"
  ALL_JOBS_SUCCEEDED=1
  SUCCESSFUL_AOD_LIST="${RUN_ROOT}/successful_aod_files.txt"
  SUCCESSFUL_JOB_MANIFEST="${RUN_ROOT}/successful_jobs.tsv"
  SUMMARY_TMP="${RUN_ROOT}/job_summary.tmp"
  TOTAL_SUCCESSFUL_EVENTS=0
  > "${SUCCESSFUL_AOD_LIST}"
  > "${SUCCESSFUL_JOB_MANIFEST}"
  > "${SUMMARY_TMP}"

  awk -F '\t' '
    NR > 1 {
      exitval[$1] = $7
      runtime[$1] = $4
    }
    END {
      for (job in exitval) {
        printf "%s\t%s\t%s\n", job, exitval[job], runtime[job]
      }
    }
  ' "${RUN_ROOT}/parallel.log" | sort -n -k1,1 > "${SUMMARY_TMP}"

  while IFS="${TAB_CHAR}" read -r job_seq job_exit job_runtime; do
    job_id=$(printf '%02d' "${job_seq}")
    job_dir="${RUN_ROOT}/job_${job_id}"
    heartbeat_file="${job_dir}/eventLoopHeartBeat.txt"
    job_report="${job_dir}/jobReport.json"
    job_target=$(awk -F '\t' -v dir="${job_dir}" '$2 == dir { print $3; exit }' "${JOB_MANIFEST}")
    job_read=0
    job_status="FAILED"

    if [ -f "${heartbeat_file}" ]; then
      job_read=$(get_heartbeat_events_read "${heartbeat_file}")
    fi

    if [ -f "${job_report}" ] && grep -q '"exitCode": 0' "${job_report}"; then
      job_status="OK"
      job_read="${job_target}"
    elif [ "${job_exit}" = "0" ]; then
      job_status="OK"
    fi

    if [ -n "${job_target}" ] && [ "${job_read}" -gt "${job_target}" ]; then
      job_read="${job_target}"
    fi

    aod_file="${job_dir}/AOD_${job_id}.root"
    if [ "${job_status}" = "OK" ] && [ -f "${aod_file}" ]; then
      printf '%s\n' "${aod_file}" >> "${SUCCESSFUL_AOD_LIST}"
      printf '%s\t%s\t%s\t%s\n' "${job_id}" "${job_dir}" "${job_target}" "${aod_file}" >> "${SUCCESSFUL_JOB_MANIFEST}"
      TOTAL_SUCCESSFUL_EVENTS=$((TOTAL_SUCCESSFUL_EVENTS + job_target))
    else
      ALL_JOBS_SUCCEEDED=0
    fi

    printf '  job_%s | status=%s | exit=%s | runtime=%ss | progress=%s/%s\n' \
      "${job_id}" "${job_status}" "${job_exit}" "${job_runtime}" "${job_read}" "${job_target}"
  done < "${SUMMARY_TMP}"

  rm -f "${SUMMARY_TMP}"
}

print_idpvm_heartbeat_progress() {
  idpvm_total=0
  idpvm_seen=0
  idpvm_finished=0

  while IFS="${TAB_CHAR}" read -r job_id original_job_dir job_target aod_file; do
    idpvm_job_dir="${IDPVM_WORKDIR}/job_${job_id}"
    idpvm_heartbeat_file="${idpvm_job_dir}/eventLoopHeartBeat.txt"
    idpvm_job_report="${idpvm_job_dir}/jobReport.json"
    idpvm_read=0

    if [ -f "${idpvm_heartbeat_file}" ]; then
      idpvm_seen=$((idpvm_seen + 1))
      idpvm_read=$(get_heartbeat_events_read "${idpvm_heartbeat_file}")
    fi

    if [ -f "${idpvm_job_report}" ]; then
      idpvm_finished=$((idpvm_finished + 1))
      if grep -q '"exitCode": 0' "${idpvm_job_report}"; then
        idpvm_read="${job_target}"
      fi
    fi

    if [ "${idpvm_read}" -gt "${job_target}" ]; then
      idpvm_read="${job_target}"
    fi

    idpvm_total=$((idpvm_total + idpvm_read))
  done < "${SUCCESSFUL_JOB_MANIFEST}"

  timestamp=$(date '+%H:%M:%S')
  echo "[${timestamp}] IDPVM approx ${idpvm_total}/${TOTAL_SUCCESSFUL_EVENTS} events read | heartbeats ${idpvm_seen}/${IDPVM_JOB_COUNT} | finished ${idpvm_finished}/${IDPVM_JOB_COUNT}"
}

print_idpvm_job_summary() {
  echo "IDPVM summary:"
  IDPVM_ALL_JOBS_SUCCEEDED=1
  IDPVM_ROOT_LIST="${IDPVM_WORKDIR}/idpvm_root_files.txt"
  IDPVM_SUMMARY_TMP="${IDPVM_WORKDIR}/idpvm_summary.tmp"
  > "${IDPVM_ROOT_LIST}"
  > "${IDPVM_SUMMARY_TMP}"

  awk -F '\t' '
    NR > 1 {
      exitval[$1] = $7
      runtime[$1] = $4
    }
    END {
      for (job in exitval) {
        printf "%s\t%s\t%s\n", job, exitval[job], runtime[job]
      }
    }
  ' "${IDPVM_WORKDIR}/parallel.log" | sort -n -k1,1 > "${IDPVM_SUMMARY_TMP}"

  while IFS="${TAB_CHAR}" read -r job_seq job_exit job_runtime; do
    job_id=$(printf '%02d' "${job_seq}")
    idpvm_job_dir="${IDPVM_WORKDIR}/job_${job_id}"
    idpvm_heartbeat_file="${idpvm_job_dir}/eventLoopHeartBeat.txt"
    idpvm_job_report="${idpvm_job_dir}/jobReport.json"
    job_target=$(awk -F '\t' -v wanted_id="${job_id}" '$1 == wanted_id { print $3; exit }' "${SUCCESSFUL_JOB_MANIFEST}")
    idpvm_root_file="${idpvm_job_dir}/IDPVM_${job_id}.root"
    job_read=0
    job_status="FAILED"

    if [ -f "${idpvm_heartbeat_file}" ]; then
      job_read=$(get_heartbeat_events_read "${idpvm_heartbeat_file}")
    fi

    if [ -f "${idpvm_job_report}" ] && grep -q '"exitCode": 0' "${idpvm_job_report}"; then
      job_status="OK"
      job_read="${job_target}"
    elif [ "${job_exit}" = "0" ]; then
      job_status="OK"
    fi

    if [ -n "${job_target}" ] && [ "${job_read}" -gt "${job_target}" ]; then
      job_read="${job_target}"
    fi

    if [ "${job_status}" = "OK" ] && [ -f "${idpvm_root_file}" ]; then
      printf '%s\n' "${idpvm_root_file}" >> "${IDPVM_ROOT_LIST}"
    else
      IDPVM_ALL_JOBS_SUCCEEDED=0
    fi

    printf '  job_%s | status=%s | exit=%s | runtime=%ss | progress=%s/%s\n' \
      "${job_id}" "${job_status}" "${job_exit}" "${job_runtime}" "${job_read}" "${job_target}"
  done < "${IDPVM_SUMMARY_TMP}"

  rm -f "${IDPVM_SUMMARY_TMP}"
}

run_parallel_idpvm() {
  if [ "${RUN_IDPVM}" != "1" ]; then
    echo "Skipping parallel IDPVM + hadd merge: RUN_IDPVM=${RUN_IDPVM}"
    return 0
  fi

  if [ "${ALL_JOBS_SUCCEEDED:-0}" != "1" ]; then
    echo "Skipping parallel IDPVM + hadd merge: not all reconstruction jobs finished successfully."
    return 0
  fi

  if ! command -v runIDPVM.py >/dev/null 2>&1; then
    echo "Skipping parallel IDPVM + hadd merge: runIDPVM.py was not found in PATH."
    return 1
  fi

  if ! command -v hadd >/dev/null 2>&1; then
    echo "Skipping parallel IDPVM + hadd merge: hadd was not found in PATH."
    return 1
  fi

  if [ ! -s "${SUCCESSFUL_JOB_MANIFEST}" ]; then
    echo "Skipping parallel IDPVM + hadd merge: no successful AOD files were collected."
    return 1
  fi

  IDPVM_WORKDIR="${RUN_ROOT}/${IDPVM_WORKDIR_NAME}"
  mkdir -p "${IDPVM_WORKDIR}"
  IDPVM_MANIFEST="${IDPVM_WORKDIR}/job_manifest.tsv"
  IDPVM_JOB_COUNT=$(wc -l < "${SUCCESSFUL_JOB_MANIFEST}")
  cp "${SCRIPT_DIR}/run_idpvm.sh" "${IDPVM_WORKDIR}/run_idpvm.sh"
  > "${IDPVM_MANIFEST}"

  while IFS="${TAB_CHAR}" read -r job_id original_job_dir job_target aod_file; do
    idpvm_job_dir="${IDPVM_WORKDIR}/job_${job_id}"
    idpvm_launch_script="${idpvm_job_dir}/launch.sh"
    idpvm_output_root="${idpvm_job_dir}/IDPVM_${job_id}.root"

    mkdir -p "${idpvm_job_dir}"

    cat <<EOF > "${idpvm_launch_script}"
#!/bin/sh
set -eu
cd "${idpvm_job_dir}"
export ATHENA_CORE_NUMBER="${IDPVM_ATHENA_CORES}"
export IDPVM_MAX_EVENTS="${job_target}"
export IDPVM_INPUT_FILES="${aod_file}"
export IDPVM_OUTPUT_FILE="IDPVM_${job_id}.root"
sh ../run_idpvm.sh > output.log 2>&1
EOF

    chmod +x "${idpvm_launch_script}"
    printf '%s\t%s\t%s\t%s\t%s\n' "${job_id}" "${idpvm_job_dir}" "${job_target}" "${idpvm_launch_script}" "${idpvm_output_root}" >> "${IDPVM_MANIFEST}"
  done < "${SUCCESSFUL_JOB_MANIFEST}"

  echo "Running parallel IDPVM on ${IDPVM_JOB_COUNT} AOD files before hadd merge"

  if [ "${USE_HEARTBEAT_PROGRESS}" -eq 1 ]; then
    echo "IDPVM heartbeat progress enabled: polling every ${HEARTBEAT_INTERVAL}s"
  fi

  set +e
  parallel --colsep '\t' --jobs "${IDPVM_JOB_COUNT}" --joblog "${IDPVM_WORKDIR}/parallel.log" '{4}' :::: "${IDPVM_MANIFEST}" &
  idpvm_parallel_pid=$!

  if [ "${USE_HEARTBEAT_PROGRESS}" -eq 1 ]; then
    while kill -0 "${idpvm_parallel_pid}" 2>/dev/null; do
      print_idpvm_heartbeat_progress
      sleep "${HEARTBEAT_INTERVAL}"
    done
  fi

  wait "${idpvm_parallel_pid}"
  idpvm_run_exit_code=$?
  set -e

  if [ "${USE_HEARTBEAT_PROGRESS}" -eq 1 ]; then
    print_idpvm_heartbeat_progress
  fi

  print_idpvm_job_summary

  if [ "${idpvm_run_exit_code}" -ne 0 ] || [ "${IDPVM_ALL_JOBS_SUCCEEDED:-0}" != "1" ]; then
    echo "Skipping hadd merge: not all parallel IDPVM jobs finished successfully."
    return "${idpvm_run_exit_code}"
  fi

  echo "Merging parallel IDPVM ROOT files with hadd"

  set +e
  (
    cd "${IDPVM_WORKDIR}"
    hadd -f "${IDPVM_OUTPUT_FILE}" $(cat "${IDPVM_ROOT_LIST}") > hadd.log 2>&1
  )
  idpvm_merge_exit_code=$?
  set -e

  if [ "${idpvm_merge_exit_code}" -ne 0 ]; then
    echo "hadd merge failed with exit code ${idpvm_merge_exit_code}."
    return "${idpvm_merge_exit_code}"
  fi

  echo "Merged IDPVM ROOT file: ${IDPVM_WORKDIR}/${IDPVM_OUTPUT_FILE}"

  return 0
}

if [ ! -f "${SOURCE_RDO_LIST}" ]; then
  echo "Source RDO list not found: ${SOURCE_RDO_LIST}"
  exit 1
fi

RDO_LIST_LABEL=$(basename "${SOURCE_RDO_LIST}")
RDO_LIST_LABEL=${RDO_LIST_LABEL%.*}
RDO_LIST_LABEL=$(printf '%s' "${RDO_LIST_LABEL}" | sed 's/[^A-Za-z0-9._-]/_/g')

AVAILABLE_FILES=$(wc -l < "${SOURCE_RDO_LIST}")
REQUIRED_FILES=$(( (MAX_EVENTS + EVENTS_PER_FILE - 1) / EVENTS_PER_FILE ))

if [ "${REQUIRED_FILES}" -gt "${AVAILABLE_FILES}" ]; then
  echo "Requested ${MAX_EVENTS} events, but only ${AVAILABLE_FILES} RDO files are available."
  exit 1
fi

RUN_ROOT="${SCRIPT_DIR}/jobs/run_$(date +%Y%m%d_%H%M%S)_${RDO_LIST_LABEL}_evt${MAX_EVENTS}_jobs${NUM_JOBS}"
CHUNK_DIR="${RUN_ROOT}/chunks"
SELECTED_RDO_LIST="${RUN_ROOT}/selected_rdo_files.txt"
JOB_MANIFEST="${RUN_ROOT}/job_manifest.tsv"

mkdir -p "${CHUNK_DIR}"

head -n "${REQUIRED_FILES}" "${SOURCE_RDO_LIST}" > "${SELECTED_RDO_LIST}"
split -d -n "l/${NUM_JOBS}" --additional-suffix=.txt "${SELECTED_RDO_LIST}" "${CHUNK_DIR}/rdo_chunk_"

remaining_events="${MAX_EVENTS}"
actual_jobs=0
> "${JOB_MANIFEST}"

for chunk_file in "${CHUNK_DIR}"/rdo_chunk_*.txt; do
  if [ ! -s "${chunk_file}" ]; then
    continue
  fi

  actual_jobs=$((actual_jobs + 1))
  job_id=$(printf '%02d' "${actual_jobs}")
  job_dir="${RUN_ROOT}/job_${job_id}"
  job_rdo_list="${job_dir}/rdo_files.txt"
  job_events_capacity=$(( $(wc -l < "${chunk_file}") * EVENTS_PER_FILE ))

  if [ "${remaining_events}" -lt "${job_events_capacity}" ]; then
    job_max_events="${remaining_events}"
  else
    job_max_events="${job_events_capacity}"
  fi

  mkdir -p "${job_dir}"
  cp "${SCRIPT_DIR}/run_reco_tf.sh" "${job_dir}/run_reco_tf.sh"
  cp "${chunk_file}" "${job_rdo_list}"

  cat <<EOF > "${job_dir}/launch.sh"
#!/bin/sh
set -eu
cd "${job_dir}"
export ATHENA_CORE_NUMBER="${ATHENA_CORES_PER_JOB}"
export MAX_EVENTS="${job_max_events}"
export AOD_OUTFILE="AOD_${job_id}.root"
sh ./run_reco_tf.sh "${TRITON_URL}" "${TRITON_PORT}" > output.log 2>&1
EOF

  chmod +x "${job_dir}/launch.sh"
  printf '%s\t%s\t%s\t%s\n' "${job_id}" "${job_dir}" "${job_max_events}" "${job_dir}/launch.sh" >> "${JOB_MANIFEST}"
  remaining_events=$((remaining_events - job_max_events))
done

if [ "${actual_jobs}" -eq 0 ]; then
  echo "No jobs were created."
  exit 1
fi

PARALLEL_PROGRESS_FLAG=''
USE_HEARTBEAT_PROGRESS=0
case "${PROGRESS_MODE}" in
  heartbeat)
    USE_HEARTBEAT_PROGRESS=1
    ;;
  bar)
    PARALLEL_PROGRESS_FLAG='--bar'
    ;;
  eta)
    PARALLEL_PROGRESS_FLAG='--eta'
    ;;
  none)
    ;;
  auto)
    if [ -t 1 ]; then
      USE_HEARTBEAT_PROGRESS=1
    fi
    ;;
esac

echo "Prepared ${actual_jobs} jobs under ${RUN_ROOT}"
echo "Starting ${actual_jobs} parallel Athena jobs with ATHENA_CORE_NUMBER=${ATHENA_CORES_PER_JOB}"

if [ -n "${PARALLEL_PROGRESS_FLAG}" ]; then
  echo "Progress reporting enabled: ${PARALLEL_PROGRESS_FLAG}"
fi

if [ "${USE_HEARTBEAT_PROGRESS}" -eq 1 ]; then
  echo "Heartbeat progress enabled: polling every ${HEARTBEAT_INTERVAL}s"
fi

if [ "${USE_HEARTBEAT_PROGRESS}" -eq 1 ]; then
  set +e
  parallel --colsep '\t' --jobs "${actual_jobs}" --joblog "${RUN_ROOT}/parallel.log" '{4}' :::: "${JOB_MANIFEST}" &
  parallel_pid=$!

  while kill -0 "${parallel_pid}" 2>/dev/null; do
    print_heartbeat_progress
    sleep "${HEARTBEAT_INTERVAL}"
  done

  wait "${parallel_pid}"
  parallel_exit_code=$?
  set -e
else
  set +e
  parallel ${PARALLEL_PROGRESS_FLAG} --colsep '\t' --jobs "${actual_jobs}" --joblog "${RUN_ROOT}/parallel.log" '{4}' :::: "${JOB_MANIFEST}"
  parallel_exit_code=$?
  set -e
fi

print_job_summary

set +e
run_parallel_idpvm
idpvm_exit_code=$?
set -e

if [ "${idpvm_exit_code}" -ne 0 ]; then
  echo "Parallel IDPVM + hadd merge step failed with exit code ${idpvm_exit_code}."
fi

echo "All jobs completed. Reconstruction outputs are stored under ${RUN_ROOT}/job_* and IDPVM outputs under ${RUN_ROOT}/${IDPVM_WORKDIR_NAME}"

if [ "${idpvm_exit_code}" -ne 0 ]; then
  exit "${idpvm_exit_code}"
fi

exit "${parallel_exit_code}"