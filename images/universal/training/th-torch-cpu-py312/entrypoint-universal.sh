#!/usr/bin/env bash
set -euo pipefail
# Runtime-only entrypoint for the training image.
#
# Workbench mode was removed — this image is exclusively a training runtime.
# The workload (TrainJob / ClusterTrainingRuntime spec) must supply the command.

if [ "$#" -eq 0 ]; then
    echo "Error: no command provided. This is a runtime-only training image; the workload must supply the command." >&2
    exit 1
fi

exec "$@"
