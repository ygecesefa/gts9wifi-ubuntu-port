#!/bin/bash
# Build and install radxa-pkg/qcom-va-driver (qcom_drv_video.so + msm_drv_video.so)
# natively on arm64 Ubuntu 24.04 for Qualcomm Iris VA-API hardware video decoding.
set -euo pipefail

REPO_URL=${QCOM_VA_DRIVER_REPO:-https://github.com/radxa-pkg/qcom-va-driver.git}
REF=${QCOM_VA_DRIVER_REF:-main}
WORKDIR=${QCOM_VA_DRIVER_WORKDIR:-/tmp/qcom-va-driver-build}

sudo apt-get update -qq
sudo apt-get install -y --no-install-recommends \
	git meson ninja-build g++ pkg-config \
	libva-dev libdrm-dev libegl-dev libgles-dev libgbm-dev vainfo

rm -rf "$WORKDIR"
git clone --depth 1 --branch "$REF" "$REPO_URL" "$WORKDIR"
cd "$WORKDIR"
meson setup build --buildtype=release --prefix=/usr --libdir=lib/aarch64-linux-gnu \
	-Dgpu_copy=enabled -Dcdsp_vpp=disabled -Dvulkan_vpp=disabled
ninja -C build -j"$(nproc)"
sudo ninja -C build install
rm -rf "$WORKDIR"

vainfo --display drm --device /dev/dri/renderD128
