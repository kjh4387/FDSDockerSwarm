# Multi-platform Dockerfile for FDS Worker
# This Dockerfile creates a Linux-based worker that expects FDS to be pre-installed
# on the host system and mounted into the container

FROM python:3.9-slim

WORKDIR /app

# Install system dependencies for both Linux and potential Windows compatibility
RUN apt-get update && apt-get install -y \
    cifs-utils \
    && rm -rf /var/lib/apt/lists/*

# Copy requirements and install Python dependencies
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Copy worker script
COPY worker.py .

# Note: FDS must be installed on the host system and mounted into the container
# For Linux: Install FDS and mount the installation directory
# For Windows: Mount the Windows FDS installation directory

# The FDS_PATH environment variable should point to the mounted FDS directory

# Run worker
CMD ["python", "-u", "worker.py"]