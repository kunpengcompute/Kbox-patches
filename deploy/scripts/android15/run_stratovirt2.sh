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

/usr/bin/stratovirt \
    -machine virt,gic-version=3,dump-guest-core=off,mem-share=on \
    -accel kvm \
    -m size=4096M,maxmem=4100M \
    -smp 4,cores=4,threads=1 \
    -uuid 699acfc4-c8c4-11e7-882b-5065f31dc101 \
    -drive file=./etc/bootloader_aarch64/bootloader.stratovirt,if=pflash,unit=0,readonly=true \
    -rtc base=utc \
    -qmp unix:/tmp/stratovirt.sock,server,nowait \
    -cpu host \
    -drive file=./cuttlefish/instances/cvd-1/os_composite.img,if=none,format=raw,id=drive-virtio-disk0,aio=threads \
    -device virtio-blk-pci,drive=drive-virtio-disk0,id=virtio-disk0,bus=pcie.0,addr=0x2,bootindex=1 \
    -drive file=./cuttlefish/instances/cvd-1/persistent_composite.img,if=none,format=raw,id=drive-virtio-disk1,aio=threads \
    -device virtio-blk-pci,drive=drive-virtio-disk1,id=virtio-disk1,bus=pcie.0,addr=0x3 \
    -drive file=./cuttlefish/instances/cvd-1/sdcard.img,if=none,format=raw,id=drive-virtio-disk2,aio=threads \
    -device virtio-blk-pci,drive=drive-virtio-disk2,id=virtio-disk2,bus=pcie.0,addr=0x4 \
    -boot strict=on \
    -msg timestamp=on \
    -serial file,path=./cuttlefish/instances/cvd-1/internal/serial-log-file \
    -device virtio-serial-pci,id=virtio-serial0,bus=pcie.0,addr=0x11,max-ports=31 \
    -chardev file,id=hvc0,path=./cuttlefish/instances/cvd-1/internal/kernel-log-file \
    -device virtconsole,id=hvc0,chardev=hvc0,nr=0 \
    -chardev null,id=hvc1 \
    -device virtconsole,id=hvc1,chardev=hvc1,nr=1 \
    -chardev null,id=hvc2 \
    -device virtconsole,id=hvc2,chardev=hvc2,nr=2 \
    -chardev pipe,id=hvc3,path=./cuttlefish/instances/cvd-1/internal/keymaster_fifo_vm \
    -device virtconsole,id=hvc3,chardev=hvc3,nr=3 \
    -chardev pipe,id=hvc4,path=./cuttlefish/instances/cvd-1/internal/gatekeeper_fifo_vm \
    -device virtconsole,id=hvc4,chardev=hvc4,nr=4 \
    -chardev null,id=hvc5 \
    -device virtconsole,id=hvc5,chardev=hvc5,nr=5 \
    -chardev null,id=hvc6 \
    -device virtconsole,id=hvc6,chardev=hvc6,nr=6 \
    -chardev null,id=hvc7 \
    -device virtconsole,id=hvc7,chardev=hvc7,nr=7 \
    -chardev null,id=hvc8 \
    -device virtconsole,id=hvc8,chardev=hvc8,nr=8 \
    -chardev pipe,id=hvc9,path=./cuttlefish/instances/cvd-1/internal/uwb_fifo_vm \
    -device virtconsole,id=hvc9,chardev=hvc9,nr=9 \
    -chardev pipe,id=hvc10,path=./cuttlefish/instances/cvd-1/internal/oemlock_fifo_vm \
    -device virtconsole,id=hvc10,chardev=hvc10,nr=10 \
    -chardev pipe,id=hvc11,path=./cuttlefish/instances/cvd-1/internal/keymint_fifo_vm \
    -device virtconsole,id=hvc11,chardev=hvc11,nr=11 \
    -chardev null,id=hvc12 \
    -device virtconsole,id=hvc12,chardev=hvc12,nr=12 \
    -chardev null,id=hvc13 \
    -device virtconsole,id=hvc13,chardev=hvc13,nr=13 \
    -chardev null,id=hvc14 \
    -device virtconsole,id=hvc14,chardev=hvc14,nr=14 \
    -chardev null,id=hvc15 \
    -device virtconsole,id=hvc15,chardev=hvc15,nr=15 \
    -chardev null,id=hvc16 \
    -device virtconsole,id=hvc16,chardev=hvc16,nr=16 \
    -chardev null,id=hvc17 \
    -device virtconsole,id=hvc17,chardev=hvc17,nr=17 \
    -chardev null,id=hvc18 \
    -device virtconsole,id=hvc18,chardev=hvc18,nr=18 \
    -chardev null,id=hvc19 \
    -device virtconsole,id=hvc19,chardev=hvc19,nr=19 \
    -chardev null,id=hvc20 \
    -device virtconsole,id=hvc20,chardev=hvc20,nr=20 \
    -chardev null,id=hvc21 \
    -device virtconsole,id=hvc21,chardev=hvc21,nr=21 \
    -chardev null,id=hvc22 \
    -device virtconsole,id=hvc22,chardev=hvc22,nr=22 \
    -chardev null,id=hvc23 \
    -device virtconsole,id=hvc23,chardev=hvc23,nr=23 \
    -chardev null,id=hvc24 \
    -device virtconsole,id=hvc24,chardev=hvc24,nr=24 \
    -chardev null,id=hvc25 \
    -device virtconsole,id=hvc25,chardev=hvc25,nr=25 \
    -chardev null,id=hvc26 \
    -device virtconsole,id=hvc26,chardev=hvc26,nr=26 \
    -chardev null,id=hvc27 \
    -device virtconsole,id=hvc27,chardev=hvc27,nr=27 \
    -chardev null,id=hvc28 \
    -device virtconsole,id=hvc28,chardev=hvc28,nr=28 \
    -chardev null,id=hvc29 \
    -device virtconsole,id=hvc29,chardev=hvc29,nr=29 \
    -chardev null,id=hvc30 \
    -device virtconsole,id=hvc30,chardev=hvc30,nr=30 \
    -device vhost-vsock-pci,id=vsock0,guest-cid=3,bus=pcie.0,addr=0x6 \
    -netdev tap,id=hostnet0,ifname=cvd-mtap-01 -device virtio-net-pci,id=net0,netdev=hostnet0,bus=pcie.0,addr=0x8,mac=00:1a:11:e0:cf:00 \
    -netdev tap,id=hostnet1,ifname=cvd-etap-01 -device virtio-net-pci,id=net1,netdev=hostnet1,bus=pcie.0,addr=0x9,mac=00:1a:11:e1:cf:00 \
    -object rng-random,id=objrng0,filename=/dev/urandom -device virtio-rng-pci,id=rng0,rng=objrng0,bus=pcie.0,addr=0x5,max-bytes=1024,period=2000 \
    -device virtio-gpu-pci,id=gpu0,bus=pcie.0,addr=0x10,xres=720,yres=1280 \

#    -incoming file:./snapshot

#    -vnc 127.0.0.1:544 \
#    -drive file=/home/cf14/flash0.raw,if=pflash,unit=1,readonly=false \
#    -netdev tap,id=hostnet1,ifname=cvd-etap-01 -device virtio-net-pci,id=net1,netdev=hostnet1,bus=pcie.0,addr=0x9,mac=00:1a:11:e1:cf:00 \
#    -netdev tap,id=hostnet2,ifname=cvd-wtap-01 -device virtio-net-pci,id=net2,netdev=hostnet2,bus=pcie.0,addr=0x13,mac=00:1a:11:e2:cf:00 \
