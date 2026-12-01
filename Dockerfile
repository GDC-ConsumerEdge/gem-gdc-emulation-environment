# Copyright 2026 Google LLC
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     https://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

# Multi-stage tooling image for GEM:
#   - `builder`: non-interactive image for the Cloud Build pipelines
#     (cloudbuild/builder/cloudbuild.yaml).
#   - `toolbox` (default): local interactive container with uv, tmux, and
#     persistent shell history for provisioning clusters and running the REST API.
ARG CLOUD_SDK_VERSION=584.0.0
FROM gcr.io/google.com/cloudsdktool/google-cloud-cli:${CLOUD_SDK_VERSION}-slim AS builder

ARG TERRAFORM_VERSION=1.16.6
ARG TARGETARCH

ENV DEBIAN_FRONTEND=noninteractive \
    PIP_BREAK_SYSTEM_PACKAGES=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        jq \
        openssh-client \
        python3 \
        python3-pip \
        tmux \
        unzip \
    && rm -rf /var/lib/apt/lists/*

RUN ARCH="${TARGETARCH:-$(dpkg --print-architecture)}" \
    && curl -fsSL "https://releases.hashicorp.com/terraform/${TERRAFORM_VERSION}/terraform_${TERRAFORM_VERSION}_linux_${ARCH}.zip" -o /tmp/tf.zip \
    && unzip -q /tmp/tf.zip -d /usr/local/bin \
    && rm /tmp/tf.zip \
    && terraform version

# Install collections to /usr/share/ansible/collections rather than the default
# ~/.ansible/collections (/root/.ansible/collections at build time), because
# Cloud Build overrides HOME=/workspace at runtime.
RUN pip3 install --no-cache-dir \
        "ansible-core>=2.21,<2.22" \
    && ansible --version \
    && ansible-galaxy collection install -p /usr/share/ansible/collections \
        ansible.posix \
        community.general \
        community.crypto

ENV ANSIBLE_HOST_KEY_CHECKING=False \
    ANSIBLE_FORCE_COLOR=True

WORKDIR /workspace

###
# Local interactive toolbox image (default build target).
###
FROM builder AS toolbox

COPY --from=ghcr.io/astral-sh/uv:0.8.3 /uv /uvx /usr/local/bin/
COPY ansible/roles/motd/templates/gem-logo.ans /etc/motd

RUN uv --version

# Persist shell history across sessions and print the GEM banner on interactive shells
RUN printf '\nshopt -s histappend\ncat /etc/motd\n' >> /root/.bashrc

# Set USER/LOGNAME to `gem` so gcloud compute ssh and ansible/inventory.sh
# connect as `gem` rather than `root` on GCE instances.
ENV UV_LINK_MODE=copy \
    REPO_ROOT=/gem \
    HISTFILE=/gem/gem_toolbox_bash_history \
    HISTSIZE=10000 \
    HISTFILESIZE=20000 \
    PROMPT_COMMAND="history -a" \
    USER=gem \
    LOGNAME=gem

WORKDIR /gem

CMD ["/bin/bash"]
