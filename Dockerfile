# syntax=docker/dockerfile:1
# CI image for services/deploy's GitLab pipeline. Bakes in everything
# .gitlab-ci.yml's before_script otherwise installs fresh on every job
# (ansible-core, the pinned collections, git, openssh-client, the
# python deps the inline scripts use) - that install path is what kept
# hanging on this fleet's runner (apt-get stuck on both `git` and
# `openssh-client` installs, more than once, at different points).
# Pulling one pre-built image sidesteps it entirely.
#
# Built by .github/workflows/build.yml and published to
# ghcr.io/j551n-ncloud/deploy-ci-image. Bump a pin here, push, and the
# next build carries it - no separate deploy-repo change needed unless
# .gitlab-ci.yml's own use of these tools changes.

# vwsm reads secrets from the Secrets Manager of a Vaultwarden fork
# (github.com/j551n-ncloud/vaultwarden-sm-tools). services/deploy's
# lookup plugin runs it on the controller, which is this image.
#
# The released program, one file without shared libraries. The build
# stops if a download does not have the checksum written here. To
# update: change VWSM_VERSION and both checksums, from SHA256SUMS of
# the release.
ARG VWSM_VERSION=0.1.0
FROM scratch AS vwsm-amd64
ARG VWSM_VERSION
ADD --checksum=sha256:0daa373c817f08976eb48ebacc492e853f76f13582388c6fc6eb841e0f301187 \
    https://github.com/j551n-ncloud/vaultwarden-sm-tools/releases/download/vwsm-${VWSM_VERSION}/vwsm-linux-amd64 /vwsm
FROM scratch AS vwsm-arm64
ARG VWSM_VERSION
ADD --checksum=sha256:9dcf8eb1ec49f6d398b58c0189adc8c63117b062ffac4eae33587ee1bbfca075 \
    https://github.com/j551n-ncloud/vaultwarden-sm-tools/releases/download/vwsm-${VWSM_VERSION}/vwsm-linux-arm64 /vwsm
# TARGETARCH is the processor type this image is built for
FROM vwsm-${TARGETARCH} AS vwsm

FROM python:3.12-slim

# git: only roles's detect-changes job needs it (git diff against
# history) - GitLab's docker executor clones via its own helper image,
# so no job here needs git for checkout itself.
# openssh-client: .ansible_deploy needs it to reach hosts over SSH.
RUN apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends \
       git \
       openssh-client \
    && rm -rf /var/lib/apt/lists/*

# Same pin as requirements.yml's ansible-core comment there: an
# unbounded range could change deploy behaviour with no change in the
# deploy repo. Keep these two files' pins in sync by hand.
RUN pip install --no-cache-dir \
      "ansible-core>=2.16,<2.18" \
      requests \
      pyyaml

# Mirrors deploy/requirements.yml exactly - same upper-bound reasoning:
# community.docker's docker_compose_v2 parameters have shifted across
# majors, so pin, don't float.
RUN ansible-galaxy collection install \
      "community.docker:>=3.10.0,<6.0.0" \
      "ansible.posix:>=1.5.0,<3.0.0"

COPY --from=vwsm --chmod=0755 /vwsm /usr/local/bin/vwsm

# Fails the build loudly if either pin resolved to something broken,
# rather than finding out on the next real deploy.
RUN ansible --version \
    && ansible-galaxy collection list \
    && git --version \
    && ssh -V \
    && python3 -c "import requests, yaml" \
    && vwsm --version
