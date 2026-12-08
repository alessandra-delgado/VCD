FROM ubuntu:24.04
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update && apt-get install -y --no-install-recommends \
      sysbench fio iozone3 iperf3 python3 \
      build-essential perl git curl proxychains4 \
      iproute2 ethtool iputils-ping procps util-linux ca-certificates \
 && curl -fsSL https://tailscale.com/install.sh | sh \
 && rm -rf /var/lib/apt/lists/*
RUN apt-get update && apt-get install -y --no-install-recommends locales \
 && locale-gen en_US.UTF-8 \
 && rm -rf /var/lib/apt/lists/*
ENV LC_ALL=en_US.UTF-8

# UnixBench
RUN git clone https://github.com/kdlucas/byte-unixbench.git /opt/byte-unixbench \
 && make -C /opt/byte-unixbench/UnixBench
ENV UNIXBENCH=/opt/byte-unixbench/UnixBench

WORKDIR /bench
COPY bench.sh stream.c entrypoint-aci.sh ./
RUN chmod +x bench.sh entrypoint-aci.sh
ENTRYPOINT ["./entrypoint-aci.sh"]
