#!/bin/bash
# Copyright 2026 Huawei Technologies Co., Ltd.
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#     http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

HOME=$PWD ./bin/launch_cvd \
--gpu_mode=guest_swiftshader \
--extra_kernel_cmdline="arm64.nompam console=hvc0 androidboot.selinux=permissive damon_reclaim.enabled=Y damon_reclaim.min_age=60000000 damon_reclaim.quota_ms=100 damon_reclaim.quota_sz=1073741824 damon_reclaim.quota_reset_interval_ms=1000 damon_reclaim.wmarks_high=900 damon_reclaim.wmarks_mid=700 damon_reclaim.wmarks_low=200 damon_reclaim.skip_anon=Y damon_reclaim.wmarks_interval=5000000 page_reporting.page_reporting_order=5" \
--extra_bootconfig_args="androidboot.boot_devices=7fc0000000.pcie" \
--start_webrtc=true \
--start_gnss_proxy=false \
--enable_host_bluetooth=false \
--enable_host_nfc=false \
--report_anonymous_usage_stats=false \
--enable_host_uwb=false \
--netsim=false \
--netsim_bt=false \
--proxy_fastboot=false \
--resume=false \
--vm_manager=qemu_cli --use_allocd=false --cpus=4
#--num_instances=3
#--enable_modem_simulator=true \
