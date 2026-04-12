# tracking-as-a-service-client-tool

Shell helpers for running ATLAS reconstruction and IDPVM validation jobs against a Triton tracking service from a containerized Athena environment.

## Contents

- `setup_client.sh`: starts the EL9 ATLAS container and sources the local client environment.
- `setup_client_for_local_server.sh`: starts the local-server Shifter container and sources its client environment.
- `setup_client_env.sh`: configures Athena 25.0.38 and default client environment variables inside the container.
- `setup_client_for_local_server_env.sh`: configures Athena 25.0.47 inside the local-server container.
- `run_parallel.sh`: splits an RDO input list into chunks and runs parallel reconstruction jobs with optional parallel IDPVM and `hadd` merge.
- `run_reco_tf.sh`: runs `Reco_tf.py` on the current RDO list.
- `run_idpvm.sh`: runs `runIDPVM.py` on a produced AOD.
- `count_rdo_events.py`: reports the number of events in each RDO file using the ROOT `CollectionTree`.
- `sample_lists/`: sample input file lists such as `ttbar.txt`.
- `jobs/`: generated run outputs created by `run_parallel.sh`.

## Requirements

- ATLAS/NERSC environment with `/global/cfs/cdirs/atlas/scripts/setupATLAS.sh` available.
- `GNU parallel` in `PATH`.
- Access to the Triton endpoint used for GNN inference.
- Athena tools available inside the container, including `Reco_tf.py`, `runIDPVM.py`, and `hadd` if IDPVM merging is enabled.

## Enter the container

Start the client environment with:

```sh
sh setup_client.sh
```

If you want the environment changes applied to your current shell instead, use:

```sh
source setup_client.sh
```

Inside the container, `setup_client_env.sh` sets up Athena 25.0.38 and restores the launch directory when possible.

For the local-server image, use:

```sh
sh setup_client_for_local_server.sh
```

That entrypoint now follows the same launcher pattern as `setup_client.sh`: it starts the container, sources `setup_client_for_local_server_env.sh`, and drops you back into an interactive shell in the launch directory.

## Run parallel reconstruction

Basic usage:

```sh
sh run_parallel.sh TRITON_URL [TRITON_PORT] [MAX_EVENTS] [NUM_JOBS] [ATHENA_CORES_PER_JOB] [RDO_LIST_FILE]
```

Example:

```sh
sh run_parallel.sh triton-cluster-svc.ml4phys.com 443 10000 4 8 ./sample_lists/ttbar.txt
```

Defaults:

- `TRITON_PORT=8001`
- `MAX_EVENTS=10000`
- `NUM_JOBS=4`
- `ATHENA_CORES_PER_JOB=8`
- `RDO_LIST_FILE=./sample_lists/ttbar.txt`

Optional environment variables for `run_parallel.sh`:

- `PROGRESS_MODE=auto|heartbeat|bar|eta|none`
- `HEARTBEAT_INTERVAL=30`
- `RUN_IDPVM=1|0`
- `IDPVM_OUTPUT_FILE=IDPVM.root`
- `IDPVM_WORKDIR_NAME=idpvm`
- `IDPVM_ATHENA_CORES=<n>`
- `EVENT_COUNT_MODE=auto|metadata|fixed`
- `EVENTS_PER_FILE=100`
- `EVENT_COUNT_CACHE_FILE=./jobs/rdo_event_counts.tsv`
- `EVENT_COUNT_REFRESH=0|1`

`run_parallel.sh` now pre-scans the input list and accumulates files until it reaches the requested event total. In `auto` mode it tries to read the real event count from metadata before creating chunks. It assumes RDO files in the same folder have the same number of events, so it only needs to inspect one file per folder. If that lookup is unavailable, it falls back to the legacy fixed estimate from `EVENTS_PER_FILE`. Use `EVENT_COUNT_MODE=metadata` to require real counts and fail fast instead of falling back.

When metadata counting is used, the script caches `RDO folder -> event count` in `jobs/rdo_event_counts.tsv` by default, so later runs can reuse previously counted folders instead of reopening files from that directory. Existing file-level cache entries are still accepted. Set `EVENT_COUNT_REFRESH=1` to ignore the cache and rewrite entries, or override the location with `EVENT_COUNT_CACHE_FILE`.

You can inspect a list directly before launching jobs:

```sh
python count_rdo_events.py --from-list ./sample_lists/ttbar.txt
```

Outputs are written under `jobs/run_<timestamp>_<label>_evt<events>_jobs<count>/`.

## Sample lists

Sample input lists live under `sample_lists/`:

- `sample_lists/ttbar.txt`
- `sample_lists/single_e.txt`
- `sample_lists/single_mu.txt`
- `sample_lists/single_pi.txt`

You can also pass your own list file as the sixth argument to `run_parallel.sh`.

## Git

This directory can be initialized as a standalone Git repository. Generated outputs under `jobs/` and local setup artifacts such as `.asetup.save` should remain untracked.