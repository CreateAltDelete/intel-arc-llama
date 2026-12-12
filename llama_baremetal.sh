#!/bin/bash

# ==============================================================================
# Llama.cpp SYCL Bare-Metal Setup for Intel Arc Battlemage (Ubuntu 26.04 LTS)
# ==============================================================================

set -e

if [ "$EUID" -ne 0 ]; then
  echo "Please run this script with sudo."
  exit 1
fi

ACTUAL_USER=${SUDO_USER:-$USER}
USER_HOME=$(eval echo ~$ACTUAL_USER)
LLAMA_DIR="$USER_HOME/llama.cpp"

echo "Starting bare-metal SYCL setup for user: $ACTUAL_USER on Ubuntu 26.04 LTS"

# Note: HWE kernel installation is removed. Ubuntu 26.04 LTS ships with a modern
# Linux kernel natively, providing out-of-the-box support for the B50 'xe' driver.

# ==============================================================================
# 1. Install Intel Compute Runtimes (Level Zero & OpenCL)
# Documentation: https://dgpu-docs.intel.com/driver/client/overview.html
# ==============================================================================
echo "--- Installing official Intel Graphics PPA and Compute Runtimes ---"
apt-get update
apt-get install -y software-properties-common
add-apt-repository -y ppa:kobuk-team/intel-graphics
apt-get update

# Install the essential compute packages and dev packages required for SYCL
apt-get install -y libze-intel-gpu1 libze1 intel-metrics-discovery intel-opencl-icd clinfo intel-gsc libze-dev intel-ocloc

# ==============================================================================
# 2. Install oneAPI Toolkit & Build Dependencies
# Documentation: https://www.intel.com/content/www/us/en/docs/oneapi/installation-guide-linux/2024-2/apt.html
# ==============================================================================
echo "--- Installing Intel oneAPI repository and compilation prerequisites ---"
wget -O- https://apt.repos.intel.com/intel-gpg-keys/GPG-PUB-KEY-INTEL-SW-PRODUCTS.PUB | gpg --dearmor | tee /usr/share/keyrings/oneapi-archive-keyring.gpg > /dev/null
echo "deb [signed-by=/usr/share/keyrings/oneapi-archive-keyring.gpg] https://apt.repos.intel.com/oneapi all main" | tee /etc/apt/sources.list.d/oneAPI.list

apt-get update
apt-get install -y intel-cpp-essentials intel-oneapi-dnnl intel-oneapi-dnnl-devel cmake pkg-config build-essential libssl-dev

# ==============================================================================
# 3. Clone the Repository
# ==============================================================================
echo "--- Cloning llama.cpp ---"
if [ ! -d "$LLAMA_DIR" ]; then
    su - "$ACTUAL_USER" -c "git clone https://github.com/ggml-org/llama.cpp $LLAMA_DIR"
else
    echo "Directory $LLAMA_DIR already exists. Pulling the latest mainline branch..."
    su - "$ACTUAL_USER" -c "cd $LLAMA_DIR && git pull"
fi

# ==============================================================================
# 4. Compile with SYCL Support
# ==============================================================================
echo "--- Compiling llama.cpp with SYCL backend ---"
su - "$ACTUAL_USER" -c "
    cd $LLAMA_DIR
    rm -rf build
    source /opt/intel/oneapi/setvars.sh
    cmake -B build -DGGML_SYCL=ON -DGGML_SYCL_TARGET=INTEL -DCMAKE_C_COMPILER=icx -DCMAKE_CXX_COMPILER=icpx -DGGML_SYCL_F16=ON -DLLAMA_OPENSSL=ON
    cmake --build build --config Release -j \$(nproc)
"

# ==============================================================================
# 5. Create the Systemd Service
# ==============================================================================
echo "--- Creating systemd service ---"
SERVICE_FILE="/etc/systemd/system/llama-sycl.service"

cat <<EOF > "$SERVICE_FILE"
[Unit]
Description=Llama.cpp SYCL Server for Intel Arc B50
After=network-online.target

[Service]
Type=simple
User=$ACTUAL_USER
Group=$ACTUAL_USER
WorkingDirectory=$LLAMA_DIR

# Intel Arc stability variables
Environment="ZES_ENABLE_SYSMAN=1"

# Launch the server natively
ExecStart=/bin/bash -c "source /opt/intel/oneapi/setvars.sh && exec ./build/bin/llama-server -m $USER_HOME/models/Qwen_Qwen3-14B-Q4_K_M.gguf --host 0.0.0.0 -ngl 99 -c 16384 -fa off --port 8080"

Restart=always
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now llama-sycl.service

echo "=============================================================================="
echo "Setup Complete!"
echo "=============================================================================="