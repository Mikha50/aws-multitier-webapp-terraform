#!/bin/bash
set -euo pipefail

# Ensure 2 GB swap on small instances so dnf and Erlang/RabbitMQ do not get OOM-killed on RHEL 9
if ! swapon --show | grep -q '/swapfile'; then
    dd if=/dev/zero of=/swapfile bs=64M count=32
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
fi

dnf --disableplugin=subscription-manager -y install curl socat logrotate

# Add official Erlang and RabbitMQ repositories for RHEL 9 (EL9)
curl -fsSL https://packagecloud.io/install/repositories/rabbitmq/erlang/script.rpm.sh | bash
curl -fsSL https://packagecloud.io/install/repositories/rabbitmq/rabbitmq-server/script.rpm.sh | bash

dnf --disableplugin=subscription-manager -y install erlang rabbitmq-server

systemctl enable --now rabbitmq-server

# Allow remote access and create lab user with full vhost permissions
echo '[{rabbit, [{loopback_users, []}]}].' > /etc/rabbitmq/rabbitmq.config
rabbitmqctl add_user test test || true
rabbitmqctl set_user_tags test administrator
rabbitmqctl set_permissions -p / test ".*" ".*" ".*"

systemctl restart rabbitmq-server
