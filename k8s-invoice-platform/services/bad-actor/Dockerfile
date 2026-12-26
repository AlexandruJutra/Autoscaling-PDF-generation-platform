FROM ubuntu:22.04
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates curl dnsutils iproute2 iputils-ping net-tools \
    python3 python3-pip python3-venv \
    && rm -rf /var/lib/apt/lists/* \
    && useradd -m app
WORKDIR /app
COPY requirements.txt .
RUN python3 -m venv /opt/venv \
    && /opt/venv/bin/pip install --no-cache-dir -r requirements.txt
ENV PATH="/opt/venv/bin:${PATH}"
COPY . .
USER app
CMD ["sleep", "infinity"]
