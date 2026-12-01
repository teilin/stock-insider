# Build context is the repository root:
#   docker build -f jobs/us/Dockerfile .
FROM debian:bookworm-slim AS build
ARG ZIG_VERSION=0.17.1
ARG ZIG_SHA256=3581863e3cbcfd0fce0efc682ce7e9e93da96668a977791d356a26d2a7e9b17a
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl xz-utils libpq-dev \
 && rm -rf /var/lib/apt/lists/*
RUN curl -fsSL -o /tmp/zig.tar.xz https://ziglang.org/download/${ZIG_VERSION}/zig-x86_64-linux-${ZIG_VERSION}.tar.xz \
 && echo "${ZIG_SHA256}  /tmp/zig.tar.xz" | sha256sum -c - \
 && mkdir -p /opt/zig && tar -xJf /tmp/zig.tar.xz -C /opt/zig --strip-components=1 && rm /tmp/zig.tar.xz
ENV PATH=/opt/zig:$PATH
WORKDIR /src
COPY shared ./shared
COPY jobs/us ./jobs/us
RUN cd jobs/us && zig build -Doptimize=ReleaseSafe

FROM debian:bookworm-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates libpq5 \
 && rm -rf /var/lib/apt/lists/* && useradd --system --no-create-home app
COPY --from=build /src/jobs/us/zig-out/bin/insider-job-us /usr/local/bin/insider-job-us
USER app
ENTRYPOINT ["/usr/local/bin/insider-job-us"]
