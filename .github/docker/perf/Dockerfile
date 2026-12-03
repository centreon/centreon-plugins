# Measurement environment of .github/scripts/perf/run.sh: every target runs in
# it, so that they share the same perl, libc and valgrind. Debian trixie, the
# current stable: moving to another distribution later shifts every metric. The
# perl connector is packaged for it from Centreon 26.10 on. Its package does not
# declare its dependency on centreon-clib.
FROM debian:trixie

ENV DEBIAN_FRONTEND=noninteractive LANG=C.UTF-8

RUN apt-get update \
  && apt-get install -y --no-install-recommends ca-certificates gnupg wget \
    valgrind strace time python3 python3-venv perl libsnmp-perl libjson-perl libjson-xs-perl \
  && echo 'deb https://packages.centreon.com/apt-standard trixie-26.10-stable main' \
    > /etc/apt/sources.list.d/centreon.list \
  && wget -qO- https://apt-key.centreon.com | gpg --dearmor > /etc/apt/trusted.gpg.d/centreon.gpg \
  && apt-get update \
  && apt-get install -y --no-install-recommends centreon-clib centreon-connector-perl \
  && rm -rf /var/lib/apt/lists/*

# SNMP agent simulator serving the snmpwalk files of the robot tests, pinned so
# that its answers do not change between measurements
RUN python3 -m venv /opt/snmpsim \
  && /opt/snmpsim/bin/pip install --no-cache-dir \
    snmpsim==1.2.2 pysmi==2.0.0 pysnmp==7.1.26 pyasn1==0.6.3
