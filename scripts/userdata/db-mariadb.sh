#!/bin/bash
set -euo pipefail

# Ensure 2 GB swap on small instances (e.g. t2.micro / t3.micro) so dnf does not get OOM-killed on RHEL 9
if ! swapon --show | grep -q '/swapfile'; then
    dd if=/dev/zero of=/swapfile bs=64M count=32
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
fi

# Install MariaDB and Git from RHEL 9 RHUI repositories
dnf --disableplugin=subscription-manager -y install git mariadb-server

systemctl enable --now mariadb

# Non-interactive DB & user setup (lab defaults; override for production)
DB_NAME="accounts"
DB_USER="admin"
DB_PASS="admin123"

mysql <<SQL
CREATE DATABASE IF NOT EXISTS ${DB_NAME};
CREATE USER IF NOT EXISTS '${DB_USER}'@'%' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'%';
DELETE FROM mysql.user WHERE User='';
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\\_%';
FLUSH PRIVILEGES;
SQL

# Clone application repo and seed initial database schema
rm -rf /tmp/sourcecodeseniorwr
git clone -b Master https://github.com/abdelrahmanonline4/sourcecodeseniorwr.git /tmp/sourcecodeseniorwr
mysql "${DB_NAME}" < /tmp/sourcecodeseniorwr/src/main/resources/db_backup.sql
rm -rf /tmp/sourcecodeseniorwr

systemctl restart mariadb
