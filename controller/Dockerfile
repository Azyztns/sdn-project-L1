FROM python:3.8-slim

# Install system deps
RUN apt-get update && apt-get install -y --no-install-recommends \
    gcc \
    libffi-dev \
    libssl-dev \
    && rm -rf /var/lib/apt/lists/*

# Pin all dependencies before installing ryu
RUN pip install --no-cache-dir setuptools==58.0.0 wheel && \
    pip install --no-cache-dir \
        eventlet==0.25.0 \
        dnspython==2.2.1 \
        greenlet==2.0.2 \
        msgpack==1.0.8

# Install ryu (which may upgrade some deps, but we'll pin them back)
RUN pip install --no-cache-dir ryu

# Override dnspython back to compatible version
RUN pip install --no-cache-dir dnspython==2.3.0 eventlet==0.25.0

# Expose ports
EXPOSE 6653 8080

ENTRYPOINT ["ryu-manager"]
