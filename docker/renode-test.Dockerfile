# Renode + renode-test (Robot Framework) for the tests in robot/.
# Layered on the pinned board image (docker/Dockerfile); bump both tags together.
ARG BASE=ner-renode:1.17.1-20261213
FROM ${BASE}

RUN apt-get update \
 && apt-get install -y --no-install-recommends python3 python3-venv \
 && rm -rf /var/lib/apt/lists/*

# Renode's robot requirements, in a venv first on PATH (renode-test runs `python3`).
RUN python3 -m venv /opt/robot-venv \
 && cd /opt/renode/tests \
 && /opt/robot-venv/bin/pip install --no-cache-dir -r requirements.txt
ENV PATH=/opt/robot-venv/bin:$PATH

ENTRYPOINT ["/opt/renode/renode-test"]
