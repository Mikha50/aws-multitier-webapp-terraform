#!/bin/bash
set -euo pipefail

# Ensure 2 GB swap on small instances so dnf and Maven builds do not get OOM-killed on RHEL 9
if ! swapon --show | grep -q '/swapfile'; then
    dd if=/dev/zero of=/swapfile bs=64M count=32
    chmod 600 /swapfile
    mkswap /swapfile
    swapon /swapfile
    echo '/swapfile swap swap defaults 0 0' >> /etc/fstab
fi

dnf --disableplugin=subscription-manager -y install java-11-openjdk java-11-openjdk-devel git maven wget tar

# Install Apache Tomcat 9
TOMCAT_VERSION="9.0.98"
TOMCAT_DIR="/opt/tomcat"

id -u tomcat >/dev/null 2>&1 || useradd -r -m -U -d "${TOMCAT_DIR}" -s /bin/false tomcat

wget -q "https://archive.apache.org/dist/tomcat/tomcat-9/v${TOMCAT_VERSION}/bin/apache-tomcat-${TOMCAT_VERSION}.tar.gz" -O /tmp/tomcat.tar.gz
mkdir -p "${TOMCAT_DIR}"
tar -xzf /tmp/tomcat.tar.gz -C "${TOMCAT_DIR}" --strip-components=1
rm -f /tmp/tomcat.tar.gz

chown -R tomcat:tomcat "${TOMCAT_DIR}"
chmod -R u+x "${TOMCAT_DIR}/bin"

cat > /etc/systemd/system/tomcat.service <<EOF
[Unit]
Description=Apache Tomcat Web Application Container
After=network.target

[Service]
Type=forking
User=tomcat
Group=tomcat

Environment="JAVA_HOME=/usr/lib/jvm/java-11-openjdk"
Environment="CATALINA_PID=${TOMCAT_DIR}/temp/tomcat.pid"
Environment="CATALINA_HOME=${TOMCAT_DIR}"
Environment="CATALINA_BASE=${TOMCAT_DIR}"

ExecStart=${TOMCAT_DIR}/bin/startup.sh
ExecStop=${TOMCAT_DIR}/bin/shutdown.sh

Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

# Clone, configure backend endpoints for Route 53, and build application WAR
rm -rf /tmp/sourcecodeseniorwr
git clone -b Master https://github.com/abdelrahmanonline4/sourcecodeseniorwr.git /tmp/sourcecodeseniorwr
cd /tmp/sourcecodeseniorwr

sed -i 's/\r$//' src/main/resources/application.properties
sed -i 's|jdbc:mysql://db01:3306|jdbc:mysql://db01.vprofile.mikha:3306|g' src/main/resources/application.properties
sed -i 's/^jdbc.username=.*/jdbc.username=admin/' src/main/resources/application.properties
sed -i 's/^jdbc.password=.*/jdbc.password=admin123/' src/main/resources/application.properties
sed -i 's/^memcached.active.host=.*/memcached.active.host=mq01.vprofile.mikha/' src/main/resources/application.properties
sed -i 's/^memcached.standBy.host=.*/memcached.standBy.host=mq01.vprofile.mikha/' src/main/resources/application.properties
sed -i 's/^rabbitmq.address=.*/rabbitmq.address=rmq01.vprofile.mikha/' src/main/resources/application.properties
sed -i 's/^rabbitmq.username=.*/rabbitmq.username=test/' src/main/resources/application.properties
sed -i 's/^rabbitmq.password=.*/rabbitmq.password=test/' src/main/resources/application.properties

mvn clean install -DskipTests

rm -rf "${TOMCAT_DIR}/webapps/ROOT" "${TOMCAT_DIR}/webapps/ROOT.war"
cp target/*.war "${TOMCAT_DIR}/webapps/ROOT.war"
chown tomcat:tomcat "${TOMCAT_DIR}/webapps/ROOT.war"

systemctl daemon-reload
systemctl enable --now tomcat
