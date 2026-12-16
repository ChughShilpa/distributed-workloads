# ROCm Training Runtime Image Dockerfile
#
# FIPS-friendly Features:
# - Build tools are isolated in intermediate stage
# - Final image contains only runtime dependencies
# - Uses pip install (additive) to preserve base image packages
#
# Build Modes:
# - Midstream (default): DOWNSTREAM=false - installs system packages and sets env vars
# - Downstream: DOWNSTREAM=true - skips midstream-only sections (base image has them)

################################################################################
# Build Arguments
################################################################################
# AIPCC channel-matched base image, pinned by epoch tag + digest.
# The base's pip.conf is pre-configured for this channel
# (see the com.redhat.aiplatform.index_url label). On every base tag
# bump, verify the label still points at the PRODUCTION index:
#   skopeo inspect --override-arch amd64 --override-os linux \
#     docker://quay.io/aipcc/base-images/rocm7.14-torch2.12-el9.8:<tag> \
#     | jq -r '.Labels."com.redhat.aiplatform.index_url"'
ARG BASE_IMAGE=quay.io/aipcc/base-images/rocm7.14-torch2.12-el9.8:rocm7.14-torch2.12-1797306650@sha256:2bd6cd75af7be67cbf646a3374e230050f65f1e905430e393e97cdc76fcd0d79
ARG PYTHON_VERSION=3.12
ARG DOWNSTREAM=false

################################################################################
# Build Stage - Install Python Dependencies
################################################################################
FROM ${BASE_IMAGE} AS builder

USER 0
WORKDIR /tmp/deps

# Copy requirements files
COPY --chown=1001:0 pyproject.toml requirements.txt ./

# Switch to user 1001 for pip installations
USER 1001
WORKDIR /opt/app-root/src

# Install pinned dependencies
# No --index-url needed: the AIPCC base image's pip.conf is pre-configured
# for this channel (verify via the com.redhat.aiplatform.index_url label).
RUN pip install --no-cache-dir --no-deps \
    -r /tmp/deps/requirements.txt

# Fix permissions for OpenShift
ARG PYTHON_VERSION
USER 0
RUN chmod -R g+w /opt/app-root/lib/python${PYTHON_VERSION}/site-packages \
 && fix-permissions /opt/app-root -P

# Clean up
RUN rm -rf /tmp/deps

################################################################################
# Final Stage - FIPS-friendly Runtime
################################################################################
FROM ${BASE_IMAGE} AS final

LABEL name="th-torch-rocm-py312" \
      summary="ROCm 7.14 Python 3.12 Training Hub 12 PyTorch 2.12.0 image on UBI9" \
      description="ROCm training image - runtime ML stack on UBI9" \
      io.k8s.display-name="ROCm Python 3.12 Training Runtime Image" \
      io.k8s.description="ROCm training image: runtime by default."

USER 0
WORKDIR /opt/app-root/src

################################################################################
# MIDSTREAM ONLY: Environment variables and system packages
# Controlled by ARG DOWNSTREAM (default: false)
# - DOWNSTREAM=false (midstream): Installs ROCm dev tools, RDMA packages, sets env vars
# - DOWNSTREAM=true: Skips this section (AIPCC base image has everything pre-configured)
################################################################################
ARG DOWNSTREAM

# ROCm 7.14 environment variables
# ROCM_HOME=/opt/rocm/core per ROCm 7.14 layout (backward compat symlinks at /opt/rocm/)
ENV ROCM_HOME=/opt/rocm/core \
    HIP_PATH=/opt/rocm/core \
    PATH=/opt/rocm/core/bin:/opt/rocm/core/hip/bin:${PATH} \
    LD_LIBRARY_PATH=/usr/local/lib64/glibc-compat:/opt/rocm/core/lib:/opt/rocm/core/lib64:${LD_LIBRARY_PATH}

# PyArrow TLS workaround (RHELAI-2417)
ENV LD_PRELOAD=/usr/lib64/libjemalloc.so.2

# MPI environment: the channel torch wheel links libmpi.so.40 and
# libmpi_cxx.so.40 from the base's openmpi (4.1.6-7.el9ai at /usr/lib64/openmpi),
# but the base sets no LD_LIBRARY_PATH/ldconfig entry for it - without this ENV
# block, `import torch` fails with "libmpi_cxx.so.40: cannot open shared object
# file". Same block as the cpu/cuda variants.
ENV MPI_HOME=/usr/lib64/openmpi \
    PATH=/usr/local/bin:/usr/lib64/openmpi/bin:${PATH} \
    LD_LIBRARY_PATH=/usr/lib64/openmpi/lib:${LD_LIBRARY_PATH}

# System packages (MIDSTREAM ONLY - skipped when DOWNSTREAM=true)
# ROCm packages are provided by the base image.
COPY mellanox.repo /etc/yum.repos.d/

RUN if [ "${DOWNSTREAM}" != "true" ]; then \
    echo "MIDSTREAM BUILD: Installing system packages..." && \
    # --disablerepo='mlnx_ofed*': the Mellanox repo ships its own openmpi that
    # obsoletes the base's openmpi-4.1.6-7.el9ai and installs to a different
    # prefix, breaking torch's libmpi_cxx.so.40 lookup. All listed packages
    # come from the RHEL repos (same guard as the cuda variant).
    dnf install -y --setopt=install_weak_deps=False --disablerepo='mlnx_ofed*' \
        # perl-interpreter, not the perl meta-package: the meta pulls perl-devel ->
        # redhat-rpm-config -> gcc-plugin-annobin, and no annobin build matches the
        # base's gcc-11.5.0-15.el9_8. perl-interpreter provides /usr/bin/perl.
        perl-interpreter \
        mesa-libGL \
        skopeo \
        libibverbs-utils \
        infiniband-diags \
        libibumad \
        librdmacm \
        librdmacm-utils \
        rdma-core \
        numactl-devel \
        protobuf && \
    dnf clean all && rm -rf /var/cache/dnf/* && \
    # Backward compat symlinks for /opt/rocm
    ln -sfn /opt/rocm/core/include /opt/rocm/include && \
    ln -sfn /opt/rocm/core/lib /opt/rocm/lib && \
    ln -sfn /opt/rocm/core/bin /opt/rocm/bin && \
    ln -sfn /opt/rocm/core/share /opt/rocm/share; \
else \
    echo "DOWNSTREAM BUILD: Skipping system packages (provided by base image)"; \
fi
################################################################################
# END MIDSTREAM ONLY
################################################################################

# Copy Python site-packages and CLI entry points from builder stage
ARG PYTHON_VERSION
COPY --from=builder /opt/app-root/lib/python${PYTHON_VERSION}/site-packages /opt/app-root/lib/python${PYTHON_VERSION}/site-packages
COPY --from=builder /opt/app-root/bin /opt/app-root/bin

# Remove uv from final image (not needed at runtime)
RUN rm -f /opt/app-root/bin/uv

# Copy license file
COPY LICENSE.md /licenses/rocm-license.md

# Copy entrypoint
COPY --chmod=0755 entrypoint-universal.sh /usr/local/bin/entrypoint-universal.sh

# Fix permissions for OpenShift (final stage)
RUN fix-permissions /opt/app-root -P \
 && chmod -R g+w /opt/app-root/lib/python${PYTHON_VERSION}/site-packages

# Runtime workaround for the AMD SMI / legacy ROCm SMI rsmi_init symbol collision.
# Load AMD SMI before Torch's dependencies so torchrun GPU auto-detection works.
RUN test -r "${ROCM_HOME}/lib/libamd_smi.so.26"
ENV LD_PRELOAD="${LD_PRELOAD}:${ROCM_HOME}/lib/libamd_smi.so.26"

# Replace compromised vendored roots with the clean system trust bundle
# (RHAI-50506 / CVE-2026-114406 eMudhra).
RUN set -eu; \
    system_bundle=/etc/pki/tls/certs/ca-bundle.crt; \
    for bundle in \
        /opt/app-root/lib/python${PYTHON_VERSION}/site-packages/pip/_vendor/certifi/cacert.pem \
        /opt/app-root/lib/python${PYTHON_VERSION}/site-packages/certifi/cacert.pem; do \
        cp "$system_bundle" "$bundle"; \
        [ "$(sha256sum < "$system_bundle")" = "$(sha256sum < "$bundle")" ]; \
    done

USER 1001
WORKDIR /opt/app-root/src

ENTRYPOINT ["/usr/local/bin/entrypoint-universal.sh"]
