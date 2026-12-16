# TH CPU Training Runtime Image Dockerfile (torch 2.13.0)
#
# FIPS-friendly Features:
# - Build tools are isolated in intermediate stage
# - Final image contains only runtime dependencies
# - Uses pip install (additive) to preserve base image packages
#
# Build Modes:
# - Midstream (default): DOWNSTREAM=false - installs system packages
# - Downstream: DOWNSTREAM=true - skips midstream-only sections (base image has them)

################################################################################
# Build Arguments
################################################################################
# AIPCC channel-matched base image, pinned by epoch tag + digest.
# The base's pip.conf is pre-configured for this channel
# (see the com.redhat.aiplatform.index_url label). On every base tag
# bump, verify the label still points at the PRODUCTION index:
#   skopeo inspect --override-arch amd64 --override-os linux \
#     docker://quay.io/aipcc/base-images/cpu-torch2.13-el9.8:<tag> \
#     | jq -r '.Labels."com.redhat.aiplatform.index_url"'
ARG BASE_IMAGE=quay.io/aipcc/base-images/cpu-torch2.13-el9.8:cpu-torch2.13-1797045641@sha256:9200130e4e30418ff85813898c4d2610b06cea7b23c48c70512118dc8ccc90c9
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

LABEL name="th-torch-cpu-py312" \
      summary="CPU Python 3.12 Training Hub 12 PyTorch 2.13.0 image on UBI9" \
      description="CPU training image - runtime ML stack on UBI9" \
      io.k8s.display-name="CPU Python 3.12 Training Runtime Image" \
      io.k8s.description="CPU training image: runtime by default."

USER 0
WORKDIR /opt/app-root/src

################################################################################
# MIDSTREAM ONLY: System packages
# Controlled by ARG DOWNSTREAM (default: false)
# - DOWNSTREAM=false (midstream): Installs system packages
# - DOWNSTREAM=true: Skips this section (AIPCC base image has everything pre-configured)
################################################################################
ARG DOWNSTREAM

RUN if [ "${DOWNSTREAM}" != "true" ]; then \
    echo "MIDSTREAM BUILD: Installing system packages..." && \
    dnf install -y --setopt=install_weak_deps=False \
        # perl-interpreter, not the perl meta-package: the meta pulls perl-devel ->
        # redhat-rpm-config -> gcc-plugin-annobin, and no annobin build matches the
        # base's gcc-11.5.0-15.el9_8. perl-interpreter provides /usr/bin/perl.
        perl-interpreter \
        mesa-libGL \
        protobuf \
        skopeo && \
    dnf clean all && rm -rf /var/cache/dnf/*; \
else \
    echo "DOWNSTREAM BUILD: Skipping system packages (provided by base image)"; \
fi
################################################################################
# END MIDSTREAM ONLY
################################################################################

# Copy Python site-packages and CLI entry points from builder stage
# This excludes any build artifacts (FIPS friendly)
ARG PYTHON_VERSION
COPY --from=builder /opt/app-root/lib/python${PYTHON_VERSION}/site-packages /opt/app-root/lib/python${PYTHON_VERSION}/site-packages
COPY --from=builder /opt/app-root/bin /opt/app-root/bin

# polyfile-weave registers cv2.typing stubs that trigger import cv2 during
# pkgutil scanning in multiprocessing.spawn, which fails on UBI9
RUN pip uninstall --yes polyfile-weave

# The SDK replaces the container entrypoint and execs an MPI launcher directly,
# so uid_entrypoint never runs on the launcher. The wrapper is linked at
# /usr/local/bin/mpirun and /usr/local/bin/mpiexec, which PATH lists before
# /usr/lib64/openmpi/bin.
RUN dnf install -y --setopt=install_weak_deps=False openssh-server && dnf clean all \
 && mkdir -p /var/run/sshd /home/mpiuser/.openmpi \
 && test -x /usr/lib64/openmpi/bin/mpirun \
    || { echo "ERROR: base image has no OpenMPI at /usr/lib64/openmpi"; exit 1; }

COPY mpiuser-sshd.conf /home/mpiuser/.sshd_config

# The wrapper handles arbitrary OpenShift UIDs before launching MPI. Keep the
# MPI helper names available in standard locations for OpenMPI's remote sshd.
COPY --chmod=0755 openshift-uid-exec.sh /usr/local/bin/openshift-uid-exec.sh
RUN ln -sfn openshift-uid-exec.sh /usr/local/bin/mpirun \
 && ln -sfn openshift-uid-exec.sh /usr/local/bin/mpiexec \
 && ln -sfn openshift-uid-exec.sh /usr/local/bin/uid_entrypoint.sh \
 && ln -sfn /usr/lib64/openmpi/bin/orted /usr/bin/orted \
 && ln -sfn /usr/lib64/openmpi/bin/mpiexec /usr/bin/mpiexec \
 && if [ ! -e /usr/local/bin/python ]; then \
      printf '#!/bin/sh\nexec /opt/app-root/bin/python "$@"\n' > /usr/local/bin/python \
      && chmod 0755 /usr/local/bin/python; \
    fi \
 && grep -qxF 'LD_LIBRARY_PATH=/usr/lib64/openmpi/lib' /etc/environment \
    || echo 'LD_LIBRARY_PATH=/usr/lib64/openmpi/lib' >> /etc/environment \
 && chgrp -R 0 /home/mpiuser && chmod -R g=u /home/mpiuser \
 && chmod g=u /etc/passwd

ENV MPI_HOME=/usr/lib64/openmpi \
    PATH=/usr/local/bin:/usr/lib64/openmpi/bin:${PATH} \
    LD_LIBRARY_PATH=/usr/lib64/openmpi/lib:${LD_LIBRARY_PATH}

# Copy license file
COPY LICENSE.md /licenses/cpu-license.md

# Copy entrypoint
COPY --chmod=0755 entrypoint-universal.sh /usr/local/bin/entrypoint-universal.sh

# Fix permissions for OpenShift (final stage)
RUN fix-permissions /opt/app-root -P \
 && chmod -R g+w /opt/app-root/lib/python${PYTHON_VERSION}/site-packages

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
