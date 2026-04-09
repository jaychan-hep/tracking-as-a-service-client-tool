# tracking-as-a-service-client-tool

Shell helpers for running ATLAS reconstruction and IDPVM validation jobs against a Triton tracking service from a containerized Athena environment.

## Contents

- `setup_client.sh`: starts the EL9 ATLAS container and sources the local client environment.
- `setup_client_env.sh`: configures Athena 25.0.38 and default client environment variables inside the container.
- `run_parallel.sh`: splits an RDO input list into chunks and runs parallel reconstruction jobs with optional parallel IDPVM and `hadd` merge.
- `run_reco_tf.sh`: runs `Reco_tf.py` on the current RDO list.
- `run_idpvm.sh`: runs `runIDPVM.py` on a produced AOD.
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
- `EVENTS_PER_FILE=100`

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