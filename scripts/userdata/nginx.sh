#!/bin/bash
set -euo pipefail

# Install Nginx on Ubuntu and configure reverse proxy to app01.vprofile.mikha:8080
apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y nginx

cat > /etc/nginx/sites-available/vproapp <<'EOF'
upstream vproapp {
    server app01.vprofile.mikha:8080;
}

server {
    listen 80;
    server_name _;

    location / {
        proxy_pass http://vproapp;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;

        proxy_connect_timeout 60s;
        proxy_send_timeout 120s;
        proxy_read_timeout 120s;
    }
}
EOF

ln -sf /etc/nginx/sites-available/vproapp /etc/nginx/sites-enabled/vproapp
rm -f /etc/nginx/sites-enabled/default

# Wait for Route 53 private DNS record before running nginx -t (prevents boot race condition)
for _ in $(seq 1 36); do
    if getent hosts app01.vprofile.mikha >/dev/null 2>&1; then
        break
    fi
    sleep 5
done

nginx -t
systemctl enable --now nginx
systemctl restart nginx
