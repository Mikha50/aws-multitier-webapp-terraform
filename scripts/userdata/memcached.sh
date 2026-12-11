#!/bin/bash
set -euo pipefail

# Ensure 2 GB swap on small instances so dnf does not get OOM-killed on RHEL 9
if ! swapon --show | grep -q '/swapfile'; then
    dd if=/dev/zero of=/swapfile bs=64M count=32
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
fi

dnf --disableplugin=subscription-manager -y install memcached

# Listen on all interfaces instead of 127.0.0.1 only
sed -i 's/^OPTIONS=.*/OPTIONS="-l 0.0.0.0"/' /etc/sysconfig/memcached

systemctl enable --now memcached
systemctl restart memcached
