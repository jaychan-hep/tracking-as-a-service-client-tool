#!/bin/sh

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SAMPLE_LIST_DIR="${SCRIPT_DIR}/sample_lists"
DEFAULT_RDO_LIST="${SAMPLE_LIST_DIR}/ttbar.txt"
SOURCE_RDO_LIST="${DEFAULT_RDO_LIST}"
EVENTS_PER_FILE="${EVENTS_PER_FILE:-100}"
EVENT_COUNT_MODE="${EVENT_COUNT_MODE:-auto}"
PROGRESS_MODE="${PROGRESS_MODE:-auto}"
HEARTBEAT_INTERVAL="${HEARTBEAT_INTERVAL:-30}"
TAB_CHAR=$(printf '\t')
RUN_IDPVM="${RUN_IDPVM:-1}"
IDPVM_OUTPUT_FILE="${IDPVM_OUTPUT_FILE:-IDPVM.root}"
IDPVM_WORKDIR_NAME="${IDPVM_WORKDIR_NAME:-idpvm}"
IDPVM_ATHENA_CORES="${IDPVM_ATHENA_CORES:-}"
COUNT_RDO_EVENTS_SCRIPT="${SCRIPT_DIR}/count_rdo_events.py"
EVENT_COUNT_CACHE_FILE="${EVENT_COUNT_CACHE_FILE:-${SCRIPT_DIR}/jobs/rdo_event_counts.tsv}"
EVENT_COUNT_REFRESH="${EVENT_COUNT_REFRESH:-0}"

usage() {
  echo "Usage: sh run_parallel.sh TRITON_URL [TRITON_PORT] [MAX_EVENTS] [NUM_JOBS] [ATHENA_CORES_PER_JOB] [RDO_LIST_FILE]"
  echo "Example: sh run_parallel.sh triton-cluster-svc.ml4phys.com 443 10000 4 8 ./sample_lists/ttbar.txt"
  echo "Optional env: PROGRESS_MODE=auto|heartbeat|bar|eta|none"
  echo "Optional env: HEARTBEAT_INTERVAL=30"
  echo "Optional env: RUN_IDPVM=1|0 IDPVM_OUTPUT_FILE=IDPVM.root IDPVM_WORKDIR_NAME=idpvm IDPVM_ATHENA_CORES=<n>"
  echo "Optional env: EVENT_COUNT_MODE=auto|metadata|fixed EVENTS_PER_FILE=100"
  echo "Optional env: EVENT_COUNT_CACHE_FILE=./jobs/rdo_event_counts.tsv EVENT_COUNT_REFRESH=0|1"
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

case "${EVENT_COUNT_MODE}" in
  auto|metadata|fixed)
    ;;
  *)
    echo "EVENT_COUNT_MODE must be one of: auto, metadata, fixed."
    exit 1
    ;;
esac

case "${EVENT_COUNT_REFRESH}" in
  0|1)
    ;;
  *)
    echo "EVENT_COUNT_REFRESH must be 0 or 1."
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

resolve_event_count_mode() {
  probe_file="$1"

  if [ "${EVENT_COUNT_MODE}" = "fixed" ]; then
    echo fixed
    return 0
  fi

  if ! command -v python >/dev/null 2>&1; then
    if [ "${EVENT_COUNT_MODE}" = "metadata" ]; then
      echo "python was not found in PATH, so metadata-based event counting is unavailable." >&2
      exit 1
    fi

    echo fixed
    return 0
  fi

  if python "${COUNT_RDO_EVENTS_SCRIPT}" --total-only "${probe_file}" >/dev/null 2>&1; then
    echo metadata
    return 0
  fi

  if [ "${EVENT_COUNT_MODE}" = "metadata" ]; then
    echo "Failed to read event metadata from ${probe_file}. Ensure the Athena environment is sourced." >&2
    exit 1
  fi

  echo fixed
}

get_rdo_event_count() {
  rdo_file_path="$1"
  count_mode="$2"
  cached_count=''

  if [ "${count_mode}" = "fixed" ]; then
    echo "${EVENTS_PER_FILE}"
    return 0
  fi

  if [ "${EVENT_COUNT_REFRESH}" != "1" ]; then
    cached_count=$(get_cached_rdo_event_count "${rdo_file_path}" || true)
    if [ -n "${cached_count}" ]; then
      echo "${cached_count}"
      return 0
    fi
  fi

  counted_events=$(python "${COUNT_RDO_EVENTS_SCRIPT}" --total-only "${rdo_file_path}")
  update_cached_rdo_event_count "${rdo_file_path}" "${counted_events}"
  echo "${counted_events}"
}

get_cached_rdo_event_count() {
  rdo_file_path="$1"
  rdo_dir_path=$(dirname "${rdo_file_path}")

  if [ ! -f "${EVENT_COUNT_CACHE_FILE}" ]; then
    return 1
  fi

  awk -F '\t' -v file="${rdo_file_path}" -v dir="${rdo_dir_path}" '
    $1 == dir {
      print $2
      found = 1
      exit
    }
    $1 == file {
      print $2
      found = 1
      exit
    }
    index($1, dir "/") == 1 {
      print $2
      found = 1
      exit
    }
    END {
      if (!found) exit 1
    }
  ' "${EVENT_COUNT_CACHE_FILE}"
}

update_cached_rdo_event_count() {
  rdo_file_path="$1"
  counted_events="$2"
  rdo_dir_path=$(dirname "${rdo_file_path}")
  cache_dir=$(dirname "${EVENT_COUNT_CACHE_FILE}")
  temp_cache="${EVENT_COUNT_CACHE_FILE}.tmp.$$"

  mkdir -p "${cache_dir}"

  if [ -f "${EVENT_COUNT_CACHE_FILE}" ]; then
    awk -F '\t' -v OFS='\t' -v file="${rdo_file_path}" -v dir="${rdo_dir_path}" '
      $1 != file && $1 != dir && index($1, dir "/") != 1 {
        print $1, $2
      }
    ' "${EVENT_COUNT_CACHE_FILE}" > "${temp_cache}"
  else
    > "${temp_cache}"
  fi

  printf '%s\t%s\n' "${rdo_dir_path}" "${counted_events}" >> "${temp_cache}"
  mv "${temp_cache}" "${EVENT_COUNT_CACHE_FILE}"
}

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

RUN_ROOT="${SCRIPT_DIR}/jobs/run_$(date +%Y%m%d_%H%M%S)_${RDO_LIST_LABEL}_evt${MAX_EVENTS}_jobs${NUM_JOBS}"
CHUNK_DIR="${RUN_ROOT}/chunks"
SELECTED_RDO_LIST="${RUN_ROOT}/selected_rdo_files.txt"
SELECTED_RDO_EVENT_MANIFEST="${RUN_ROOT}/selected_rdo_files.tsv"
JOB_MANIFEST="${RUN_ROOT}/job_manifest.tsv"

mkdir -p "${CHUNK_DIR}"

first_rdo_file=$(awk 'NF > 0 && $1 !~ /^#/ { print; exit }' "${SOURCE_RDO_LIST}")

if [ -z "${first_rdo_file}" ]; then
  echo "Source RDO list is empty: ${SOURCE_RDO_LIST}"
  exit 1
fi

EVENT_COUNT_MODE_RESOLVED=$(resolve_event_count_mode "${first_rdo_file}")

if [ "${EVENT_COUNT_MODE_RESOLVED}" = "metadata" ]; then
  echo "Counting one RDO file per folder from metadata before splitting jobs."
  if [ "${EVENT_COUNT_REFRESH}" = "1" ]; then
    echo "Refreshing cached folder event counts in ${EVENT_COUNT_CACHE_FILE}."
  else
    echo "Reusing cached folder event counts from ${EVENT_COUNT_CACHE_FILE} when available."
  fi
else
  echo "Using fixed EVENTS_PER_FILE=${EVENTS_PER_FILE} to estimate per-file events."
fi

selected_events_total=0
selected_file_count=0
> "${SELECTED_RDO_LIST}"
> "${SELECTED_RDO_EVENT_MANIFEST}"

while IFS= read -r rdo_file || [ -n "${rdo_file}" ]; do
  case "${rdo_file}" in
    ''|'#'*)
      continue
      ;;
  esac

  file_events=$(get_rdo_event_count "${rdo_file}" "${EVENT_COUNT_MODE_RESOLVED}")

  case "${file_events}" in
    ''|*[!0-9]*)
      echo "Failed to determine the event count for ${rdo_file}."
      exit 1
      ;;
  esac

  if [ "${file_events}" -le 0 ]; then
    echo "Skipping RDO file with no readable events: ${rdo_file}"
    continue
  fi

  printf '%s\n' "${rdo_file}" >> "${SELECTED_RDO_LIST}"
  printf '%s\t%s\n' "${rdo_file}" "${file_events}" >> "${SELECTED_RDO_EVENT_MANIFEST}"
  selected_events_total=$((selected_events_total + file_events))
  selected_file_count=$((selected_file_count + 1))

  if [ "${selected_events_total}" -ge "${MAX_EVENTS}" ]; then
    break
  fi
done < "${SOURCE_RDO_LIST}"

if [ "${selected_events_total}" -lt "${MAX_EVENTS}" ]; then
  echo "Requested ${MAX_EVENTS} events, but only ${selected_events_total} events were found across ${selected_file_count} RDO files."
  exit 1
fi

echo "Selected ${selected_file_count} RDO files covering ${selected_events_total} events."

remaining_events="${MAX_EVENTS}"
remaining_jobs="${NUM_JOBS}"
actual_jobs=0
> "${JOB_MANIFEST}"
selected_record_count=$(wc -l < "${SELECTED_RDO_EVENT_MANIFEST}")
assigned_record_count=0
current_chunk_file=''
current_job_target=0
current_chunk_events=0
current_job_id=''

start_new_job_chunk() {
  actual_jobs=$((actual_jobs + 1))
  current_job_id=$(printf '%02d' "${actual_jobs}")
  current_chunk_file="${CHUNK_DIR}/rdo_chunk_${current_job_id}.txt"
  current_chunk_events=0
  current_job_target=$(( (remaining_events + remaining_jobs - 1) / remaining_jobs ))
  > "${current_chunk_file}"
}

finalize_job_chunk() {
  if [ -z "${current_chunk_file}" ] || [ ! -s "${current_chunk_file}" ]; then
    return 0
  fi

  job_dir="${RUN_ROOT}/job_${current_job_id}"
  job_rdo_list="${job_dir}/rdo_files.txt"
  job_max_events="${current_chunk_events}"

  if [ "${remaining_events}" -lt "${job_max_events}" ]; then
    job_max_events="${remaining_events}"
  fi

  mkdir -p "${job_dir}"
  cp "${SCRIPT_DIR}/run_reco_tf.sh" "${job_dir}/run_reco_tf.sh"
  cp "${current_chunk_file}" "${job_rdo_list}"

  cat <<EOF > "${job_dir}/launch.sh"
#!/bin/sh
set -eu
cd "${job_dir}"
export ATHENA_CORE_NUMBER="${ATHENA_CORES_PER_JOB}"
export MAX_EVENTS="${job_max_events}"
export AOD_OUTFILE="AOD_${current_job_id}.root"
sh ./run_reco_tf.sh "${TRITON_URL}" "${TRITON_PORT}" > output.log 2>&1
EOF

  chmod +x "${job_dir}/launch.sh"
  printf '%s\t%s\t%s\t%s\n' "${current_job_id}" "${job_dir}" "${job_max_events}" "${job_dir}/launch.sh" >> "${JOB_MANIFEST}"
  remaining_events=$((remaining_events - job_max_events))
  remaining_jobs=$((remaining_jobs - 1))
  current_chunk_file=''
  current_job_target=0
  current_chunk_events=0
  current_job_id=''
}

start_new_job_chunk

while IFS="${TAB_CHAR}" read -r rdo_file rdo_events; do
  if [ -z "${current_chunk_file}" ]; then
    start_new_job_chunk
  fi

  printf '%s\n' "${rdo_file}" >> "${current_chunk_file}"
  current_chunk_events=$((current_chunk_events + rdo_events))
  assigned_record_count=$((assigned_record_count + 1))
  files_left=$((selected_record_count - assigned_record_count))

  if [ "${actual_jobs}" -lt "${NUM_JOBS}" ] && [ "${current_chunk_events}" -ge "${current_job_target}" ] && [ "${files_left}" -ge $((remaining_jobs - 1)) ]; then
    finalize_job_chunk
  fi
done < "${SELECTED_RDO_EVENT_MANIFEST}"

finalize_job_chunk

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