# AWS Multi-Tier Web Application Architecture (VProfile)

A multi-tier Java web application stack deployed on **AWS** using custom VPC networking, **Route 53 Private Hosted Zone** service discovery, **Terraform** Infrastructure as Code, and hardened **EC2 User Data** scripts for Ubuntu & RHEL 9.

---

## Architecture Overview

```mermaid
flowchart LR
    User["Internet User"] -->|"HTTP :80"| IGW["Internet Gateway"]
    IGW --> Nginx["nginx (Ubuntu)<br/>Public Subnet 1a<br/>SG: Frontend"]
    Nginx -->|"HTTP :8080<br/>app01.vprofile.mikha"| App["app01 - Tomcat / Java 11 (RHEL 9)<br/>Public Subnet 1a<br/>SG: Backend"]

    subgraph PrivateSubnet["Private Subnet 2b (10.0.144.0/20)"]
        DB["db01 - MariaDB :3306<br/>db01.vprofile.mikha"]
        MQ["mq01 - Memcached :11211<br/>mq01.vprofile.mikha"]
        RMQ["rmq01 - RabbitMQ :5672<br/>rmq01.vprofile.mikha"]
    end

    App -->|"MySQL :3306"| DB
    App -->|"Memcached :11211"| MQ
    App -->|"AMQP :5672"| RMQ

    PrivateSubnet -->|"Outbound packages<br/>0.0.0.0/0"| NAT["NAT Gateway<br/>Public Subnet 2b"]
    NAT --> IGW
    PrivateSubnet -.->|"S3 Traffic"| S3EP["S3 Gateway Endpoint"]
```

### Stack & Tiers
| Tier | Hostname (Route 53) | OS | Service & Port | Security Group |
| :--- | :--- | :--- | :--- | :--- |
| **Web / Reverse Proxy** | `nginx` (Public IP) | Ubuntu 24.04 | Nginx (`80`) | `Frontend` |
| **Application Server** | `app01.vprofile.mikha` | RHEL 9 | Apache Tomcat 9 / Java 11 (`8080`) | `Backend` |
| **Database** | `db01.vprofile.mikha` | RHEL 9 | MariaDB (`3306`) | `Backend` |
| **Cache** | `mq01.vprofile.mikha` | RHEL 9 | Memcached (`11211`) | `Backend` |
| **Message Broker** | `rmq01.vprofile.mikha` | RHEL 9 | RabbitMQ (`5672`) | `Backend` |

---

## Repository Structure

```text
.
├── .gitignore
├── README.md
├── nginx/
│   └── vproapp.conf                # Nginx reverse proxy config with forwarding headers
├── scripts/
│   └── userdata/
│       ├── nginx.sh                # Ubuntu Nginx setup + Route 53 DNS readiness check
│       ├── app-tomcat.sh           # RHEL 9 Java 11 + Maven build + Tomcat 9 systemd setup
│       ├── db-mariadb.sh           # RHEL 9 MariaDB setup + SQL init + seed import
│       ├── memcached.sh            # RHEL 9 Memcached setup listening on 0.0.0.0:11211
│       └── rabbitmq.sh             # RHEL 9 Erlang & RabbitMQ EL9 repo setup + user grants
└── terraform/
    ├── main.tf                     # VPC, subnets, IGW, NAT GW, SGs, EC2s, Route 53
    ├── variables.tf
    ├── outputs.tf
    └── terraform.tfvars.example
```

---

## Quick Start (Terraform)

### Prerequisites
- [Terraform](https://developer.hashicorp.com/terraform/install) `>= 1.5.0`
- AWS CLI configured (`aws configure`)
- An existing EC2 Key Pair in your target region (e.g., `my-laptop-key`)

### Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
# Edit terraform.tfvars (set key_name, aws_region, and restrict ssh_cidr to your IP)

terraform init
terraform plan
terraform apply
```

> **Note on `application.properties`:** Ensure the cloned application source (`src/main/resources/application.properties`) points its JDBC, Memcached, and RabbitMQ endpoints to `db01.vprofile.mikha`, `mq01.vprofile.mikha`, and `rmq01.vprofile.mikha`.

### Verify Connectivity
1. Open the `app_url` output from Terraform (`http://<nginx-public-ip>`).
2. Register a new user via `/registration` to verify end-to-end **Nginx -> Tomcat -> MariaDB** persistence.
3. Optional health checks from `app01`:
   ```bash
   curl -v --connect-timeout 3 telnet://db01.vprofile.mikha:3306
   curl -v --connect-timeout 3 telnet://mq01.vprofile.mikha:11211
   curl -v --connect-timeout 3 telnet://rmq01.vprofile.mikha:5672
   ```

### SSH into Private Subnet Instances (Jump Host)
```bash
ssh -i ~/.ssh/my-laptop-key.pem -o IdentitiesOnly=yes \
  -o ProxyCommand="ssh -i ~/.ssh/my-laptop-key.pem -o IdentitiesOnly=yes -W %h:%p ec2-user@<app01-public-ip>" \
  ec2-user@<private-ip>
```

### Destroy Everything (Avoid Ongoing Charges)
```bash
cd terraform
terraform destroy
```

---

## Troubleshooting & Lessons Learned

Real issues encountered and resolved while building this stack on AWS:

1. **`504 Gateway Time-out` from Nginx -> `app01:8080`:**
   - **Cause:** `app01` was attached to a default SSH-only Security Group (`launch-wizard-1`) instead of `Backend`, causing AWS to silently drop port `8080` packets from `Frontend`.
   - **Fix:** Attached `app01` to the `Backend` Security Group allowing TCP `8080` from `Frontend`.

2. **`ERR_CONNECTION_REFUSED` on Nginx Public IP (`:80`):**
   - **Cause:** Nginx started during boot before the Route 53 private record (`app01.vprofile.mikha`) existed, causing `host not found in upstream` and leaving `nginx.service` in a `failed` state.
   - **Fix:** Added a DNS readiness wait loop (`getent hosts app01.vprofile.mikha`) in `scripts/userdata/nginx.sh` before running `nginx -t` and starting the service, plus `proxy_set_header Host $host` so Tomcat redirects stay on the public host.

3. **`dnf` `Killed` (OOM) on `t2.micro` / `t3.micro` (RHEL 9):**
   - **Cause:** RHEL 9 metadata resolution with `dnf` exceeds ~717 MiB RAM when no swap space is configured.
   - **Fix:** Provision a 2 GB `/swapfile` before running `dnf` in every RHEL 9 user-data script.

4. **`Connection refused` on Private Subnet Instances (`db01`, `mq01`, `rmq01`):**
   - **Cause:** The Private Subnet lacked a NAT Gateway (`0.0.0.0/0`), so initial `dnf` and `git clone` steps timed out on `rhui.*.aws.ce.redhat.com:443` and GitHub. Additionally, a Zonal NAT Gateway must be placed inside a **Public Subnet** (not the Private Subnet itself).
   - **Fix:** Provisioned a Zonal NAT Gateway inside the Public Subnet and routed private subnet `0.0.0.0/0` traffic through it during bootstrap.

5. **RHEL 9 Package & Service Differences:**
   - **`db01` (MariaDB):** Replaced interactive `expect` + `mysql_secure_installation` and CentOS `epel-release` with direct SQL setup and RHEL 9 AppStream `mariadb-server`, and opened TCP `3306` (not `1433`) in `Backend` SG.
   - **`mq01` (Memcached):** Updated `/etc/sysconfig/memcached` to `OPTIONS="-l 0.0.0.0"` instead of `127.0.0.1` so backend nodes can connect.
   - **`rmq01` (RabbitMQ):** Replaced CentOS 8 `centos-release-rabbitmq-38` with official RabbitMQ EL9 repositories for `erlang` and `rabbitmq-server`, and granted vhost permissions via `rabbitmqctl set_permissions`.

---

## Security Notes
- Never commit `*.pem`, `*.tfstate`, or `.env` files (excluded via `.gitignore`).
- Lab credentials (`admin123` for MariaDB, `test`/`test` for RabbitMQ) in `scripts/userdata/` are for demo/learning environments only—use AWS Secrets Manager or SSM Parameter Store in production.
- Restrict `ssh_cidr` in `terraform.tfvars` to your own IP (`/32`) instead of `0.0.0.0/0`.
