# syntax=docker/dockerfile:1

# rebased/repackaged base image that only updates existing packages
ARG BASE=mbentley/ubuntu:24.04

# install version (major.minor or full version); OMADA_URL set in install-omada.sh
ARG INSTALL_VER="6.4.0.53"

# cache scope for the dependencies: INSTALL_VER without the last two numbers (6.4.0.53 -> 6.4, beta-6.4.0.53 -> beta-6.4)
ARG DEPS_CACHE_SCOPE="${INSTALL_VER%.*.*}"

# download and extract omada controller; the package isn't arch specific so this runs on the build platform
FROM --platform=$BUILDPLATFORM mbentley/ubuntu:24.04 AS omada
ARG INSTALL_VER
ARG NO_MONGODB=false
RUN --mount=type=bind,source=install-omada.sh,target=/install-omada.sh \
  /install-omada.sh

FROM ${BASE}
LABEL maintainer="Matt Bentley <mbentley@mbentley.net>"
LABEL org.opencontainers.image.source="https://github.com/mbentley/docker-omada-controller"

# valid values: amd64 (default) | arm64 | armv7l (deprecated)
ARG ARCH=amd64
ARG NO_MONGODB=false

# optional cache busting build arg (value is not actually used anywhere)
ARG MONGODB_VER

# keeps the beta and stable builds from sharing cache when they are the same release (value is not actually used anywhere)
ARG DEPS_CACHE_SCOPE

# install dependencies; packages are selected based on the major.minor version from the omada stage
RUN --mount=type=bind,source=install-deps.sh,target=/install-deps.sh \
  --mount=type=bind,from=omada,source=/omada-major-minor-ver.txt,target=/omada-major-minor-ver.txt \
  /install-deps.sh

# copy all of /opt so the parent directories come from the stage too (keeps the layer reproducible)
COPY --link --from=omada /opt /opt
COPY --link healthcheck.sh /healthcheck.sh
COPY --link entrypoint-unified.sh /entrypoint.sh

ARG INSTALL_VER
LABEL org.opencontainers.image.version="${INSTALL_VER}"

WORKDIR /opt/tplink/EAPController/lib
EXPOSE 8044 8088 8043 8843 19810/udp 27001/udp 29810/udp 29811 29812 29813 29814 29815 29816 29817
HEALTHCHECK --start-period=5m CMD /healthcheck.sh
VOLUME ["/opt/tplink/EAPController/data","/opt/tplink/EAPController/logs"]
ENTRYPOINT ["/entrypoint.sh"]
CMD ["java","-server","-Xms128m","-Xmx1024m","-XX:MaxHeapFreeRatio=60","-XX:MinHeapFreeRatio=30","-XX:+HeapDumpOnOutOfMemoryError","-XX:HeapDumpPath=/opt/tplink/EAPController/logs/java_heapdump.hprof","-Djava.awt.headless=true","-cp","/opt/tplink/EAPController/lib/*:/opt/tplink/EAPController/properties","com.tplink.smb.omada.starter.OmadaLinuxMain"]
